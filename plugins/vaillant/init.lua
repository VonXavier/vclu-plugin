--[[
    Vaillant for vclu: a Vaillant boiler or heat pump through ebusd (https://github.com/john30/ebusd)
    and MQTT. Read only: the plugin never writes to the heating.

    ebusd publishes every message on <base>/<circuit>/<name>, as JSON with --mqttjson
    ({"temp":{"value":21.5}}) or as text with fields split by ";" (21.5;ok). "<base>/list" asks for
    everything ebusd knows, and ".../get" with "?3" asks it to keep a message fresh (poll priority).
    The module the wizard writes looks like this:

        local va = Plugin.getPlugin("@vonxavier/vaillant")
        local t = va:value("700", "Z1RoomTemp", { kind = "number" })
        expose(t, "temperature", { path = "vaillant.700_z1roomtemp", name = "Salon" })
]]

local VERSION = "0.2.2"

local plugin = Plugin:new("vaillant", {
    name = "Vaillant eBusd",
    version = VERSION,
    description = "Vaillant heating through ebusd and MQTT (read only)"
})
if type(plugin.discover) ~= "function" or type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/vaillant needs vclu 1.14 or newer", 0)
end

local LIST_WAIT = 7000   -- ms for ebusd to answer <base>/list (280 messages took 5 s)
local READ_WAIT = 6000   -- ms for the bus to answer the reads asked by the wizard
local ASK_STEP = 300     -- ms between two requests: the bus is slow (2400 baud)
local SIM_STEP = 5000
local SIM_BOILER, SIM_CTRL = "simbai", "sim700"

local settings = { base = "ebusd", priority = 3 }
local seen = {}        -- circuit -> name -> the last payload ("" = known, never read)
local objs = {}        -- "circuit/name" -> { objects }
local byKey = {}
local queue, queued = {}, {}
local timers = {}
local running = nil    -- ebusd's <base>/global/running
local listening = false
local simOn, simTick = false, 0

-- plugin:setTimeout: (ms, fn) in the docs, (fn, ms) in some runtimes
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
local function yes(v) return v == true or v == "true" end
local function isSim(circuit) return circuit == SIM_BOILER or circuit == SIM_CTRL end
local function slug(s)
    return (tostring(s or ""):lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", ""))
end
local function validLevel(s) return type(s) == "string" and s ~= "" and not s:find("[/#+]") end

local function decode(s)
    if type(s) ~= "string" or s == "" then return nil end
    local ok, v = pcall(function() return JSON:decode(s) end)
    if ok and type(v) == "table" then return v end
    return nil
end

--------------------------------------------------------------------------------
-- Payloads
--------------------------------------------------------------------------------

local function clean(v)
    local t = type(v)
    if t == "number" or t == "boolean" then return v end
    if t == "string" and v ~= "" and v ~= "-" then return v end
    return nil
end

local function unwrap(f)
    if type(f) == "table" then return clean(f.value) end
    return clean(f)
end

-- all the fields of a payload, as a list in order, and by name
local function fieldsOf(payload)
    local list, named = {}, {}
    if type(payload) ~= "string" or payload == "" then return list, named end
    local first = payload:sub(1, 1)
    if first == "{" then
        local t = decode(payload)
        if not t then return list, named end
        if type(t.fields) == "table" then t = t.fields end
        local keys = {}
        for k, f in pairs(t) do
            named[tostring(k)] = unwrap(f)
            keys[#keys + 1] = tostring(k)
        end
        -- a decoded table has no order: take the order the fields have in the text
        local at = {}
        for _, k in ipairs(keys) do
            at[k] = payload:find("\"" .. (k:gsub("%W", "%%%0")) .. "\"%s*:%s*{") or math.huge
        end
        table.sort(keys, function(a, b)
            if at[a] ~= at[b] then return at[a] < at[b] end
            return a < b
        end)
        for i, k in ipairs(keys) do list[i] = { key = k, value = named[k] } end
    else
        local i = 0
        for part in (payload .. ";"):gmatch("([^;]*);") do
            i = i + 1
            list[i] = { key = tostring(i - 1), value = clean(part) }
        end
    end
    return list, named
end

-- one field: by its name (JSON), else by its position; the first one is the value
local function pick(payload, key, index)
    local list, named = fieldsOf(payload)
    if key and named[key] ~= nil then return named[key] end
    local f = list[(index or 0) + 1]
    return f and f.value
end

-- The state ebusd adds to a temperature or a pressure ("sensor"): "circuit" = the sensor is broken off
-- or not connected, "cutoff" = short circuit. The number next to it (116.06 °C) is no measurement.
local BROKEN = { circuit = "przerwa albo brak czujnika", cutoff = "zwarcie czujnika" }

local function brokenSensor(payload)
    for _, f in ipairs((fieldsOf(payload))) do
        if type(f.value) == "string" and BROKEN[f.value] then return f.value end
    end
    return nil
end

local function errorCodes(payload)
    local list = fieldsOf(payload)
    local codes = {}
    for _, f in ipairs(list) do
        local n = tonumber(f.value)
        if n and n > 0 and n < 65535 then codes[#codes + 1] = tostring(math.floor(n)) end
    end
    return codes
end

local ON = { on = true, yes = true, ["1"] = true, ["true"] = true, overrun = true }
local OFF = { off = true, no = true, ["0"] = true, ["false"] = true }

local function convert(kind, payload, opts)
    if payload == nil or payload == "" then return nil end
    if kind == "fault" then return #errorCodes(payload) > 0 and 1 or 0 end
    if kind == "faultcode" then
        local codes = errorCodes(payload)
        return #codes > 0 and table.concat(codes, ", ") or "brak"
    end
    if kind == "sensorfault" then return brokenSensor(payload) and 1 or 0 end
    if kind == "number" and brokenSensor(payload) then return nil end
    local v = pick(payload, opts.field, opts.index)
    if v == nil then return nil end
    if kind == "number" then return tonumber(v) end
    if kind == "binary" then
        local s = tostring(v):lower()
        if ON[s] then return 1 elseif OFF[s] then return 0 end
        return nil
    end
    return tostring(v)
end

--------------------------------------------------------------------------------
-- MQTT
--------------------------------------------------------------------------------

local function refresh(obj, payload)
    if obj._kind == "number" then
        local broken = brokenSensor(payload)
        if broken ~= obj._broken then
            obj._broken = broken
            plugin:log(broken and "warn" or "info", obj._name .. ": "
                .. (broken and (BROKEN[broken] .. " (" .. broken .. "), pomijam odczyt") or "czujnik znów działa"))
        end
        -- no reading at all rather than the last good one: a listener is not called with nil
        if broken then obj._value = nil return end
    end
    local v = convert(obj._kind, payload, obj._opts)
    if v == nil or v == obj._value then return end
    local old = obj._value
    obj._value = v
    local cbs = {}
    for i, cb in ipairs(obj._cbs) do cbs[i] = cb end
    for _, cb in ipairs(cbs) do
        local ok, err = pcall(cb, v, old)
        if not ok then plugin:log("warn", obj._name .. ": onChange: " .. tostring(err)) end
    end
end

local function store(circuit, name, payload)
    payload = tostring(payload or "")
    local c = seen[circuit]
    if not c then c = {} seen[circuit] = c end
    -- an empty message only says "I know it"; it does not wipe a value
    if payload == "" then
        if c[name] == nil then c[name] = "" end
        return
    end
    c[name] = payload
    for _, obj in ipairs(objs[circuit .. "/" .. name] or {}) do refresh(obj, payload) end
end

-- what ebusd already holds, at once: "<base>/list" with a payload publishes the values it has
local function askCached()
    if timers.cached then return end
    timers.cached = after(1000, function()
        timers.cached = nil
        pcall(plugin.mqttPublish, plugin, settings.base .. "/list", "1")
    end)
end

-- requests to ebusd go out one by one
local function pump()
    timers.pump = nil
    local item = table.remove(queue, 1)
    if not item then return end
    queued[item] = nil
    local ok, err = pcall(plugin.mqttPublish, plugin, settings.base .. "/" .. item .. "/get",
        "?" .. settings.priority)
    if not ok then plugin:log("warn", "Vaillant: nie mogę wysłać prośby o odczyt: " .. tostring(err)) end
    timers.pump = after(ASK_STEP, pump)
end

local function ask(circuit, name)
    if isSim(circuit) then return end
    local item = circuit .. "/" .. name
    if queued[item] then return end
    queued[item] = true
    queue[#queue + 1] = item
    if not timers.pump then timers.pump = after(ASK_STEP, pump) end
end

local function onMessage(topic, payload)
    local circuit, name = tostring(topic):match("^[^/]+/([^/]+)/([^/]+)$")
    if not circuit then return end
    if circuit == "global" then
        if name == "running" then
            local now = tostring(payload) == "true"
            if now ~= running then
                plugin:log(now and "info" or "warn", now and "ebusd działa" or "ebusd nie działa")
                -- a restarted ebusd forgot the poll priorities
                if now and running == false then
                    askCached()
                    for key in pairs(objs) do
                        local c, n = key:match("^([^/]+)/(.+)$")
                        ask(c, n)
                    end
                end
                running = now
            end
        end
        return
    end
    store(circuit, name, payload)
end

local function listen()
    if listening then return true end
    local ok, err = pcall(plugin.mqttSubscribe, plugin, settings.base .. "/+/+", onMessage)
    if not ok then
        plugin:log("warn", "Vaillant: brak MQTT: " .. tostring(err))
        return false, tostring(err)
    end
    listening = true
    return true
end

--------------------------------------------------------------------------------
-- Simulator: the payloads ebusd would publish
--------------------------------------------------------------------------------

local function j(v)
    if type(v) == "string" then return string.format("%q", v) end
    return tostring(v)
end
local function one(key, v) return "{\"" .. key .. "\":{\"value\":" .. j(v) .. "}}" end

local function simData()
    local t = simTick
    local burning = (t % 12) < 7
    local flow = burning and (38 + (t % 12) * 1.5) or (47 - (t % 12))
    local room = 21 + ((t % 20) < 10 and (t % 10) or (10 - t % 10)) / 10
    return {
        [SIM_CTRL] = {
            Z1RoomTemp = one("tempv", room),
            Z1RoomHumidity = one("humiditysensor", 44 + t % 5),
            Z1ActualRoomTempDesired = one("tempv", 21.5),
            Z1OpMode = one("opmode", "auto"),
            HwcStorageTemp = one("tempv", 52 - (t % 16) / 2),
            HwcTempDesired = one("tempv", 50),
            HwcOpMode = one("opmode", "auto"),
            DisplayedOutsideTemp = one("tempv", 3 + (t % 8) / 4),
        },
        [SIM_BOILER] = {
            Status01 = "{\"temp\":{\"value\":" .. flow .. "},\"temp_1\":{\"value\":" .. (flow - 8)
                .. "},\"temp_2\":{\"value\":3.5},\"temp_3\":{\"value\":48},\"temp_4\":{\"value\":50},"
                .. "\"pumpstate\":{\"value\":\"" .. (burning and "on" or "off") .. "\"}}",
            WaterPressure = one("press", 1.4 + (t % 3) / 10),
            Flame = one("onoff", burning and "on" or "off"),
            -- every 5 minutes a fault for half a minute, to see what an alarm does
            Currenterror = (t % 60) >= 54
                and "{\"error\":{\"value\":28},\"error_1\":{\"value\":null}}"
                or "{\"error\":{\"value\":null},\"error_1\":{\"value\":null}}",
        },
    }
end

local function simFeed()
    for circuit, messages in pairs(simData()) do
        for name, payload in pairs(messages) do store(circuit, name, payload) end
    end
end

local function simRun()
    timers.sim = after(SIM_STEP, function()
        if not simOn then return end
        simTick = simTick + 1
        simFeed()
        simRun()
    end)
end

local function startSim()
    if simOn then return end
    simOn = true
    simFeed()
    simRun()
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

local KINDS = { number = true, binary = true, text = true, fault = true, faultcode = true, sensorfault = true }

--- One value of the heating as an object for expose().
-- @param circuit string e.g. "bai", "700", "ctlv2"
-- @param name string the message, e.g. "WaterPressure"
-- @param opts table { kind = "number"|"binary"|"text"|"fault"|"faultcode"|"sensorfault", field = "temp_1", index = 1 }
function plugin:value(circuit, name, opts)
    if not validLevel(circuit) or not validLevel(name) then
        error("value(circuit, name, opts): np. value(\"bai\", \"WaterPressure\")", 2)
    end
    opts = type(opts) == "table" and opts or {}
    local kind = opts.kind or "number"
    if not KINDS[kind] then error("value: unknown kind '" .. tostring(kind) .. "'", 2) end
    local key = circuit .. "/" .. name
    local id = key .. "|" .. kind .. "|" .. tostring(opts.field) .. "|" .. tostring(opts.index)
    if byKey[id] then return byKey[id] end

    local obj = { _kind = kind, _opts = { field = opts.field, index = tonumber(opts.index) },
        _name = key .. (opts.field and ("." .. opts.field) or ""), _cbs = {}, _value = nil }
    function obj:get() return self._value end
    function obj:getValue() return self._value end
    function obj:isOnline() return isSim(circuit) or (running ~= false and self._value ~= nil) end
    function obj:onChange(cb)
        local cbs = self._cbs
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do
                if c == cb then table.remove(cbs, i) return end
            end
        end
    end
    function obj:set() plugin:log("warn", self._name .. ": tylko odczyt") end
    function obj:setValue() self:set() end

    byKey[id] = obj
    local list = objs[key]
    if not list then list = {} objs[key] = list end
    list[#list + 1] = obj

    if isSim(circuit) then startSim() else listen() askCached() ask(circuit, name) end
    if seen[circuit] and seen[circuit][name] then refresh(obj, seen[circuit][name]) end
    return obj
end

--- The last payload of a message as ebusd sent it, or nil
function plugin:raw(circuit, name)
    return seen[circuit] and seen[circuit][name]
end

function plugin:getVersion() return VERSION end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

local function configure(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    local b = trim(cfg.baseTopic)
    if b == "" then b = "ebusd" end
    if not validLevel(b) then
        plugin:log("warn", "Temat bazowy '" .. b .. "' musi być jednym poziomem (bez / + #), używam ebusd")
        b = "ebusd"
    end
    settings.base = b
    settings.priority = math.floor(math.max(1, math.min(9, tonumber(cfg.priority) or 3)))
end

plugin:onInit(function(cfg)
    configure(cfg)
    listen()
    plugin:log("info", "Vaillant " .. VERSION .. " (temat " .. settings.base .. ")")
end)

plugin:onCleanup(function()
    for _, t in pairs(timers) do pcall(plugin.clearTimer, plugin, t) end
    timers, queue, queued = {}, {}, {}
    seen, objs, byKey = {}, {}, {}
    running, listening, simOn, simTick = nil, false, false, 0
end)

--------------------------------------------------------------------------------
-- Wizard: the catalogue of known messages
--------------------------------------------------------------------------------

local function V(label, kind, expose, extra)
    local e = { label = label, kind = kind, expose = expose }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end
local function temp(label, shown) return V(label, "number", shown == false and "none" or "temperature", { unit = "°C" }) end

-- a value with the state of its sensor; the id of the value stays as in 0.1.0
local function withSensor(e, label)
    e.suffix = false
    return { e, V(label, "sensorfault", "none", { class = "problem" }) }
end

local CATALOGUE = {
    WaterPressure = withSensor(V("Ciśnienie wody", "number", "number", { unit = "bar", class = "pressure" }),
        "Czujnik ciśnienia uszkodzony"),
    FlowTemp = withSensor(temp("Temperatura zasilania"), "Czujnik zasilania uszkodzony"),
    ReturnTemp = withSensor(temp("Temperatura powrotu"), "Czujnik powrotu uszkodzony"),
    Flame = { V("Płomień", "binary", "binary_sensor") },
    Status01 = {
        V("Zasilanie", "number", "temperature", { unit = "°C", field = "temp", index = 0 }),
        V("Powrót", "number", "temperature", { unit = "°C", field = "temp_1", index = 1 }),
        V("Temperatura zewnętrzna (piec)", "number", "none", { unit = "°C", field = "temp_2", index = 2 }),
        V("Ciepła woda", "number", "none", { unit = "°C", field = "temp_3", index = 3 }),
        V("Zasobnik (piec)", "number", "none", { unit = "°C", field = "temp_4", index = 4 }),
        V("Pompa", "binary", "binary_sensor", { field = "pumpstate", index = 5, class = "running" }),
    },
    Currenterror = {
        V("Awaria", "fault", "binary_sensor", { class = "problem" }),
        V("Kody błędów", "faultcode", "text"),
    },
    RunDataStatuscode = { V("Stan pracy", "text", "text") },
    DisplayedOutsideTemp = { temp("Temperatura zewnętrzna") },
    OutsideTempAvg = { temp("Temperatura zewnętrzna średnia", false) },
    HwcStorageTemp = { temp("Ciepła woda w zasobniku") },
    HwcStorageTempTop = { temp("Zasobnik góra", false) },
    HwcStorageTempBottom = { temp("Zasobnik dół", false) },
    HwcTempDesired = { temp("Ciepła woda, zadana") },
    HwcOpMode = { V("Ciepła woda, tryb", "text", "text") },
}

-- Z1... to Z4...: the zones of a controller
local ZONE = {
    RoomTemp = temp("temperatura"),
    RoomHumidity = V("wilgotność", "number", "humidity", { unit = "%" }),
    ActualRoomTempDesired = temp("zadana teraz"),
    TempDesired = temp("zadana teraz"),
    DayTemp = temp("zadana dzienna", false),
    ManualTemp = temp("zadana ręczna", false),
    NightTemp = temp("zadana nocna", false),
    OpMode = V("tryb", "text", "text"),
    SFMode = V("funkcja specjalna", "text", "none"),
}

local function known(name)
    if CATALOGUE[name] then return CATALOGUE[name] end
    local n, rest = name:match("^Z([1-4])(%a+)$")
    local z = rest and ZONE[rest]
    if not z then return nil end
    local e = {}
    for k, v in pairs(z) do e[k] = v end
    e.label = "Strefa " .. n .. " " .. z.label
    return { e }
end

local function sorted(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

-- a zone the controller lists but nobody uses: no room temperature and 0 °C wanted
local function unusedZones(messages)
    local out = {}
    for n = 1, 4 do
        local z = "Z" .. n
        local room = convert("number", messages[z .. "RoomTemp"], {})
        local want = convert("number", messages[z .. "ActualRoomTempDesired"] or messages[z .. "TempDesired"], {})
        if room == nil and want == 0 then out[z] = true end
    end
    return out
end

local function buildRows(data, showAll)
    local rows, used = {}, {}
    local unused = {}
    local function add(circuit, name, e, payload, suffix)
        local idle = not e.other and unused[circuit][name:sub(1, 2)]
        local id = slug(circuit .. "_" .. name .. (suffix and ("_" .. suffix) or ""))
        local base, n = id, 1
        while used[id] do n = n + 1 id = base .. "_" .. n end
        used[id] = true
        local value = convert(e.kind, payload, { field = e.field, index = e.index })
        rows[#rows + 1] = {
            id = id, circuit = circuit, message = name,
            sample = value == nil and (e.kind == "number" and brokenSensor(payload) and "czujnik uszkodzony" or "brak odczytu") or (tostring(value) .. (e.unit and (" " .. e.unit) or "")),
            kind = e.kind, name = e.label .. (idle and " (nieużywana)" or ""),
            -- a known message nobody answered is listed, but not exposed by itself
            expose = (value == nil or idle) and "none" or e.expose,
            extra = JSON:encode({ field = e.field, index = e.index, unit = e.unit, class = e.class }),
            _known = e.other and 2 or 1,
        }
    end
    for _, circuit in ipairs(sorted(data)) do
        unused[circuit] = unusedZones(data[circuit])
        for _, name in ipairs(sorted(data[circuit])) do
            local payload = data[circuit][name]
            local entries = known(name)
            if entries then
                for _, e in ipairs(entries) do
                    local suffix = e.field
                    if suffix == nil and e.suffix ~= false then suffix = #entries > 1 and e.kind end
                    add(circuit, name, e, payload, suffix)
                end
            elseif showAll then
                local list = fieldsOf(payload)
                for i = 1, math.max(1, math.min(#list, 6)) do
                    local f = list[i]
                    local many = #list > 1
                    add(circuit, name, {
                        label = name .. (many and (" " .. f.key) or ""),
                        kind = (f and tonumber(f.value)) and "number" or "text",
                        expose = "none", other = true,
                        field = many and f.key or nil, index = many and (i - 1) or nil,
                    }, payload, many and f.key)
                end
            end
        end
    end
    table.sort(rows, function(a, b)
        if a._known ~= b._known then return a._known < b._known end
        if a.circuit ~= b.circuit then return a.circuit < b.circuit end
        return a.id < b.id
    end)
    for _, r in ipairs(rows) do r._known = nil end
    for i = #rows, 401, -1 do rows[i] = nil end
    return rows
end

plugin:discover(function(cfg, done)
    configure(cfg)
    local showAll = yes(cfg and cfg.showAll)
    local data = {}
    if yes(cfg and cfg.simulator) then
        for circuit, messages in pairs(simData()) do data[circuit] = messages end
    end

    local function finish(problem)
        for circuit, messages in pairs(seen) do
            if not isSim(circuit) then data[circuit] = messages end
        end
        local rows = buildRows(data, showAll)
        if #rows == 0 then
            done(nil, problem or ("Brak danych z ebusd (temat " .. settings.base .. "/…). Sprawdź, czy ebusd działa, "
                .. "łączy się z tym samym brokerem MQTT co vCLU i czy znalazł urządzenia na magistrali. "
                .. "Do wypróbowania bez pieca włącz symulator w ustawieniach"))
        else
            done(rows)
        end
    end

    local ok, err = listen()
    if ok then
        ok, err = pcall(plugin.mqttPublish, plugin, settings.base .. "/list", "")
        -- and the values it holds: only the rest has to be read from the bus
        if ok then askCached() end
    end
    if not ok then finish("Brak MQTT w vCLU: " .. tostring(err)) return end

    timers.list = after(LIST_WAIT, function()
        -- read the known messages that have no value yet, to show which of them really answer
        local asked = 0
        for _, circuit in ipairs(sorted(seen)) do
            for _, name in ipairs(sorted(seen[circuit])) do
                if seen[circuit][name] == "" and known(name) and asked < 40 then
                    ask(circuit, name)
                    asked = asked + 1
                end
            end
        end
        if asked == 0 then finish() return end
        timers.read = after(math.min(11000, READ_WAIT + asked * ASK_STEP), function() finish() end)
    end)
end)

--------------------------------------------------------------------------------
-- Wizard: the module
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s)) end

-- Where the objects go besides the vclu app and dashboards. homekitOnly() and mqttOnly() are the
-- documented switches; with homekit = false before homekitOnly() the object stays in vclu alone.
-- There is no "automatic": ebusd does not leave a trace of its own Home Assistant integration on the broker.
local TARGETS = {
    all = { note = "aplikacja vCLU, Home Assistant (MQTT) i Apple Home" },
    homekit = { call = "homekitOnly", note = "aplikacja vCLU i Apple Home" },
    mqtt = { call = "mqttOnly", note = "aplikacja vCLU i Home Assistant (MQTT)" },
    vclu = { call = "homekitOnly", noHomekit = true, note = "tylko aplikacja vCLU i dashboardy" },
}

local EXPOSE_OK = { temperature = true, humidity = true, number = true, binary_sensor = true, text = true }

plugin:moduleCode(function(cfg, rows)
    rows = rows or (cfg and cfg.devices) or {}
    local target = TARGETS[type(cfg) == "table" and tostring(cfg.publish or "") or ""] or TARGETS.all
    local out = {
        "-- Vaillant (plugin @vonxavier/vaillant " .. VERSION .. ")",
        "-- Wartości z ebusd, tylko odczyt. Zmiany: kreator pluginu (Pluginy → Konfiguruj).",
        "-- Wystawianie: " .. target.note,
        "",
        "local va = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not va then return end",
        "local log = Logger:getShared()",
        "",
    }
    local n = 0
    for i, r in ipairs(rows) do
        local grenton, as = trim(r.grenton), tostring(r.expose or "none")
        local kind = tostring(r.kind or "")
        if (EXPOSE_OK[as] or grenton ~= "") and KINDS[kind] and validLevel(r.circuit) and validLevel(r.message) then
            n = n + 1
            local info = decode(r.extra) or {}
            local opts = { "kind = " .. q(kind) }
            if type(info.field) == "string" then opts[#opts + 1] = "field = " .. q(info.field) end
            if type(info.index) == "number" then opts[#opts + 1] = "index = " .. math.floor(info.index) end
            local name = trim(r.name) ~= "" and trim(r.name) or r.id
            local v = "v" .. i
            local to = TARGETS[tostring(r.publish or "")] or target
            -- a block per value: Lua allows 200 local variables at a time
            out[#out + 1] = "do"
            out[#out + 1] = string.format("local %s = va:value(%s, %s, { %s }) -- %s", v, q(r.circuit),
                q(r.message), table.concat(opts, ", "), (name:gsub("%s+", " ")))
            if EXPOSE_OK[as] then
                local o = { "path = " .. q("vaillant." .. slug(r.id)), "name = " .. q(name) }
                if as == "number" then
                    o[#o + 1] = "readonly = true"
                    if type(info.unit) == "string" then o[#o + 1] = "unit = " .. q(info.unit) end
                    if type(info.class) == "string" then o[#o + 1] = "device_class = " .. q(info.class) end
                    o[#o + 1] = "state_class = \"measurement\""
                elseif as == "binary_sensor" and type(info.class) == "string" then
                    o[#o + 1] = "device_class = " .. q(info.class)
                elseif as == "temperature" or as == "text" then
                    o[#o + 1] = "readonly = true"
                end
                if trim(r.area) ~= "" then o[#o + 1] = "area = " .. q(trim(r.area)) end
                if to.noHomekit then o[#o + 1] = "homekit = false" end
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
                out[#out + 1] = string.format("local %s = _:get(%s)", g, q(grenton))
                out[#out + 1] = string.format("if %s then bind(%s, %s, { oneWay = true }) else log:warn(%s) end",
                    g, v, g, q("[Vaillant] brak obiektu Grenton " .. grenton))
            end
            out[#out + 1] = "end"
            out[#out + 1] = ""
        end
    end
    if n == 0 then out[#out + 1] = "-- nic nie wybrano: ustaw „Wystaw w vCLU jako” albo obiekt Grenton" end
    return table.concat(out, "\n")
end)

return plugin

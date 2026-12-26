--[[
    Home Assistant for vclu: the entities of Home Assistant as vclu objects, optionally linked
    to Grenton objects.

    The user types the address of Home Assistant and a long-lived access token. The wizard lists
    the entities and writes the module with the calls below. By hand:

        local ha = Plugin.getPlugin("@vonxavier/home-assistant")
        local lamp = ha:entity("light.salon")
        expose(lamp, "light", { path = "ha.salon", name = "Salon", area = "Salon" })
        local temp = ha:entity("sensor.salon_temperatura")
        expose(temp, "number", { path = "ha.temp", name = "Temperatura", readonly = true,
            unit = "°C", device_class = "temperature", state_class = "measurement" })

    Kinds (opts.kind), by default from the domain of the entity: switch, light, number (a reading),
    setpoint (a number that can be set), binary, text, cover, fan, climate and scene.

    Home Assistant's REST API: the state of all entities is read every few seconds (one request)
    and again, for the one entity, right after a command. Changes also arrive at once over
    Home Assistant's WebSocket (state_changed events) when vclu allows it; the read is the backup.
]]

local plugin = Plugin:new("home-assistant", {
    name = "Home Assistant",
    version = "0.3.3",
    description = "Home Assistant entities as vclu objects, optionally linked to Grenton objects"
})
if type(plugin.discover) ~= "function" or type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/home-assistant needs vclu 1.14 or newer", 0)
end

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------

local HTTP_TIMEOUT = 15000
local MAX_ROWS = 500

-- what a binary entity reports when it is on
local ACTIVE = { on = true, home = true }
local INACTIVE = { off = true, not_home = true }

-- domain -> the kind of object it becomes
local DOMAIN_KIND = {
    switch = "switch", input_boolean = "switch", automation = "switch", group = "switch",
    light = "light", cover = "cover", fan = "fan", climate = "climate",
    sensor = "number", input_number = "setpoint", number = "setpoint",
    binary_sensor = "binary", person = "binary", device_tracker = "binary",
    select = "text", input_select = "text", input_text = "text",
    scene = "scene", script = "scene", button = "scene", input_button = "scene",
    lock = "switch", vacuum = "switch", humidifier = "switch", siren = "switch",
    valve = "cover", media_player = "media", alarm_control_panel = "text",
    todo = "todo", calendar = "calendar", camera = "camera",
}

-- the order of the wizard's list: what is switched first, readings last
local DOMAIN_ORDER = {
    light = 1, switch = 2, camera = 3, cover = 3, climate = 4, fan = 5, input_boolean = 6, scene = 7, script = 8,
    button = 9, input_button = 9, automation = 10, input_number = 11, number = 11, select = 12,
    input_select = 12, input_text = 12, lock = 3, valve = 3, vacuum = 5, humidifier = 5, siren = 6,
    media_player = 6, todo = 12, calendar = 13, alarm_control_panel = 13, person = 13, binary_sensor = 14, device_tracker = 15, sensor = 16,
}

-- switch-kind domains that are not on/off: what is "on" and the services that switch it
local SWITCH = {
    lock = { on = { locked = true }, off = { unlocked = true, open = true, jammed = true },
        onSvc = "lock", offSvc = "unlock", toggle = false },
    vacuum = { on = { cleaning = true }, off = { docked = true, idle = true, paused = true, returning = true, error = true },
        onSvc = "start", offSvc = "return_to_base", toggle = false },
}

-- domains whose changes are one-way only, Home Assistant to Grenton: a Grenton script must not open a lock
local ONE_WAY = { lock = true, alarm_control_panel = true }

-- a domain's service that runs a "scene"-kind entity
local RUN = {
    scene = { "scene", "turn_on" }, script = { "script", "turn_on" },
    button = { "button", "press" }, input_button = { "input_button", "press" },
}

local settings = { url = "", interval = 10, domains = "", areas = "", labels = "", push = true }

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function decode(s)
    if type(s) ~= "string" then return nil end
    local ok, v = pcall(function() return JSON:decode(s) end)
    if ok then return v end
    return nil
end

local function round(x) return math.floor(x + 0.5) end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

-- a number from a number or a numeric text; JSON nulls and anything else give nil
local function num(x)
    local t = type(x)
    if t == "number" then return x end
    if t == "string" then return tonumber(x) end
    return nil
end

local function slug(s)
    return (tostring(s):lower():gsub("[^%w]", "_"):gsub("_+", "_"):gsub("^_", ""):gsub("_$", ""))
end

local function domainOf(id) return (tostring(id):match("^([^%.]+)%.")) end

local function answerOf(resp)
    if type(resp.json) == "table" then return resp.json end
    local body = resp.body
    if type(body) == "string" and body ~= "" then
        local j = decode(body)
        if j ~= nil then return j end
    end
    return nil
end

local function troubleOf(resp)
    local what = resp.err and tostring(resp.err) or ("HTTP " .. tostring(resp.status or 0))
    local body = tostring(resp.body or ""):gsub("%s+", " "):sub(1, 100)
    if body == "" then return what .. " (empty answer)" end
    return what .. ": " .. body
end

local function baseUrl()
    local u = (tostring(settings.url or ""):gsub("%s", ""):gsub("/+$", ""))
    if u == "" then return nil end
    if not u:match("^https?://") then u = "http://" .. u end
    return u
end

--------------------------------------------------------------------------------
-- The REST API
--------------------------------------------------------------------------------

-- cb(value, err): the JSON of the answer (or its text)
local function api(method, path, body, cb)
    local base, token = baseUrl(), plugin:secret("token")
    if not base then cb(nil, "podaj adres Home Assistanta w ustawieniach") return end
    if not token or token == "" then cb(nil, "podaj długoterminowy token w ustawieniach") return end
    plugin:httpRequest({
        url = path:match("^https?://") and path or (base .. path), method = method, json = body,
        headers = { Authorization = plugin:bearerAuth(token) },
        timeout = HTTP_TIMEOUT, parseJson = "always",
    }, function(resp)
        local status = tonumber(resp.status) or 0
        if resp.err or status < 200 or status >= 300 then
            if status == 401 then cb(nil, "Home Assistant odrzucił token (401): utwórz nowy i zapisz ustawienia") return end
            cb(nil, troubleOf(resp))
            return
        end
        local v = answerOf(resp)
        if v == nil then v = resp.body end
        cb(v)
    end)
end

local function fetchStates(cb)
    api("GET", "/api/states", nil, function(list, err)
        if type(list) ~= "table" then cb(nil, err or "unexpected answer to /api/states") return end
        cb(list)
    end)
end

--------------------------------------------------------------------------------
-- State of the entities
--------------------------------------------------------------------------------

local states = {}   -- entity_id -> the state object of Home Assistant
local objs = {}     -- entity_id -> the objects made by entity() for it (its state and its attributes)
local byKey = {}    -- what was passed to entity() -> the object
local eventSubs = {} -- event type -> { cbs = {}, subscribed = false }
local timers = {}
local poller, lastError

local function applyState(s)
    if type(s) ~= "table" or type(s.entity_id) ~= "string" then return end
    states[s.entity_id] = s
    for _, obj in ipairs(objs[s.entity_id] or {}) do
        local ok, err = pcall(function() obj:_refresh() end)
        if not ok then plugin:log("warn", obj._name .. ": " .. tostring(err)) end
    end
end

local function refreshSoon(id, delay)
    if timers[id] then return end
    timers[id] = plugin:setTimeout(delay or 1500, function()
        timers[id] = nil
        api("GET", "/api/states/" .. id, nil, function(s) if type(s) == "table" then applyState(s) end end)
    end)
end

-- a service call; Home Assistant answers with the states it changed
local function call(domain, service, data, id)
    api("POST", "/api/services/" .. domain .. "/" .. service, data or {}, function(res, err)
        if err then
            plugin:log("warn", domain .. "." .. service .. ": " .. tostring(err))
            return
        end
        if type(res) == "table" then for _, s in ipairs(res) do applyState(s) end end
        if id then refreshSoon(id) end
    end)
end

--------------------------------------------------------------------------------
-- Objects
--------------------------------------------------------------------------------

local function newBase(id)
    local obj = { _id = id, _name = id, _value = nil, _cbs = {} }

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
    -- change of an object with more than the value (a lamp's colour, a thermostat's setpoint)
    function obj:_updateSig(v, sig)
        if sig == self._sig then return end
        local old = self._value
        self._sig, self._value = sig, v
        self:_fire(v, old)
    end
    function obj:_state()
        local s = states[id]
        return s and s.state
    end
    function obj:_attr(key)
        local s = states[id]
        return s and type(s.attributes) == "table" and s.attributes[key] or nil
    end
    -- the state, or the attribute an object was made for ("sensor.x#battery")
    function obj:_reading()
        if self._attrName then return self:_attr(self._attrName) end
        return self:_state()
    end
    function obj:isOnline()
        local st = self:_state()
        return st ~= nil and st ~= "unavailable"
    end
    return obj
end

local function readOnly(obj, what)
    function obj:set() plugin:log("warn", obj._name .. ": " .. what .. " is read only") end
end

local function isOnValue(v) return v == 1 or v == true or v == "ON" or v == "on" end

local kinds = {}

-- switch, input_boolean, automation: 1 on, 0 off
function kinds.switch(id)
    local obj = newBase(id)
    local domain = domainOf(id)
    local special = SWITCH[domain] -- a lock is "on" when locked, a vacuum when cleaning
    function obj:_refresh()
        local st = self:_state()
        if special then
            if special.on[st] then self:_update(1) elseif special.off[st] then self:_update(0) end
        elseif st == "on" then self:_update(1) elseif st == "off" then self:_update(0) end
    end
    function obj:switchOn() call(domain, special and special.onSvc or "turn_on", { entity_id = id }, id) end
    function obj:switchOff() call(domain, special and special.offSvc or "turn_off", { entity_id = id }, id) end
    function obj:toggle()
        if special then
            if self._value == 1 then self:switchOff() else self:switchOn() end
        else
            call(domain, "toggle", { entity_id = id }, id)
        end
    end
    function obj:isOn() return self._value == 1 end
    function obj:set(_, v) if isOnValue(v) then self:switchOn() else self:switchOff() end end
    function obj:setValue(v) self:set(nil, v) end -- bind(a, b) writes a value by setValue
    if domain == "humidifier" then
        function obj:getHumidity() return num(self:_attr("humidity")) end
        function obj:setHumidity(h)
            h = num(h)
            if h then call("humidifier", "set_humidity", { entity_id = id, humidity = clamp(round(h), 0, 100) }, id) end
        end
        function obj:setMode(m) call("humidifier", "set_mode", { entity_id = id, mode = tostring(m) }, id) end
    end
    return obj
end

-- A light: 1/0, or with brightness a fraction 0-1 (0 off), as vclu's dimmers
function kinds.light(id)
    local obj = newBase(id)
    local function dimmable()
        local modes = obj:_attr("supported_color_modes")
        if type(modes) == "table" then
            for _, m in ipairs(modes) do if m ~= "onoff" then return true end end
            return false
        end
        return num(obj:_attr("brightness")) ~= nil
    end
    function obj:isOn() return self:_state() == "on" end
    function obj:getBrightness()
        if not self:isOn() then return 0 end
        local b = num(self:_attr("brightness"))
        return b and clamp(round(b / 255 * 100), 1, 100) or 100
    end
    function obj:getColorTemp() return num(self:_attr("color_temp_kelvin")) end
    function obj:getColor()
        local c = self:_attr("rgb_color")
        if type(c) == "table" and num(c[1]) and num(c[2]) and num(c[3]) then return c[1], c[2], c[3] end
        return nil
    end
    function obj:_refresh()
        local st = self:_state()
        if st ~= "on" and st ~= "off" then return end
        local value
        if st == "off" then value = 0
        elseif dimmable() then value = self:getBrightness() / 100
        else value = 1 end
        local r, g, b = self:getColor()
        self:_updateSig(value, table.concat({ tostring(value), tostring(self:getColorTemp()),
            tostring(r), tostring(g), tostring(b) }, "|"))
    end
    function obj:switchOn() call("light", "turn_on", { entity_id = id }, id) end
    function obj:switchOff() call("light", "turn_off", { entity_id = id }, id) end
    function obj:toggle() call("light", "toggle", { entity_id = id }, id) end
    function obj:setBrightness(p)
        p = num(p)
        if not p then return end
        if p <= 0 then self:switchOff() return end
        call("light", "turn_on", { entity_id = id, brightness_pct = clamp(round(p), 1, 100) }, id)
    end
    function obj:effects()
        local e = self:_attr("effect_list")
        return type(e) == "table" and e or {}
    end
    function obj:setEffect(name) call("light", "turn_on", { entity_id = id, effect = tostring(name) }, id) end
    function obj:setColorTemp(k)
        k = num(k)
        if k then call("light", "turn_on", { entity_id = id, color_temp_kelvin = round(k) }, id) end
    end
    function obj:setColor(r, g, b)
        r, g, b = num(r), num(g), num(b)
        if not (r and g and b) then return end
        call("light", "turn_on", { entity_id = id, rgb_color = { clamp(round(r), 0, 255), clamp(round(g), 0, 255), clamp(round(b), 0, 255) } }, id)
    end
    function obj:setValue(v)
        v = num(v)
        if not v then return end
        if v <= 0 then self:switchOff() elseif dimmable() then self:setBrightness(v * 100) else self:switchOn() end
    end
    function obj:set(_, v)
        if v == "ON" or v == true then v = 1 elseif v == "OFF" or v == false then v = 0 end
        self:setValue(v)
    end
    return obj
end

-- A number: a reading (sensor) or, as "setpoint", an input_number / number that can be set
function kinds.number(id, opts)
    local obj = newBase(id)
    local domain = domainOf(id)
    function obj:_refresh()
        local n = num(self:_reading())
        if n then self:_update(n) end
    end
    if opts.writable then
        function obj:set(_, v)
            v = num(v)
            if v then call(domain, "set_value", { entity_id = id, value = v }, id) end
        end
        function obj:setValue(v) self:set(nil, v) end
    else
        readOnly(obj, "a sensor")
    end
    return obj
end

-- A yes/no reading: a binary sensor (on), a person or a tracker (home): 1 or 0
function kinds.binary(id)
    local obj = newBase(id)
    function obj:_refresh()
        local st = self:_state()
        if ACTIVE[st] then self:_update(1) elseif INACTIVE[st] then self:_update(0) end
    end
    readOnly(obj, "a sensor")
    return obj
end

-- Text: a sensor that is not a number, a select; set(0, "option") from a script
function kinds.text(id)
    local obj = newBase(id)
    local domain = domainOf(id)
    function obj:_refresh()
        local st = self:_reading()
        if type(st) == "string" and st ~= "unavailable" and st ~= "unknown" then self:_update(st) end
    end
    function obj:modes()
        local o = self:_attr("options")
        return type(o) == "table" and o or {}
    end
    function obj:set(_, v)
        v = tostring(v)
        if domain == "select" or domain == "input_select" then
            call(domain, "select_option", { entity_id = id, option = v }, id)
        elseif domain == "input_text" then
            call(domain, "set_value", { entity_id = id, value = v }, id)
        else
            plugin:log("warn", obj._name .. ": a sensor is read only")
        end
    end
    function obj:setMode(v) self:set(0, v) end
    return obj
end

-- A cover: the value is the position, 0 closed to 100 open
function kinds.cover(id)
    local obj = newBase(id)
    local domain = domainOf(id) -- "cover", or "valve" with services of its own names
    local svc = domain == "valve"
        and { open = "open_valve", close = "close_valve", stop = "stop_valve", pos = "set_valve_position" }
        or { open = "open_cover", close = "close_cover", stop = "stop_cover", pos = "set_cover_position" }
    function obj:getPosition() return self._value end
    function obj:_refresh()
        local p = num(self:_attr("current_position"))
        if p == nil then
            local st = self:_state()
            if st == "open" then p = 100 elseif st == "closed" then p = 0 end
        end
        if p ~= nil then self:_update(clamp(round(p), 0, 100)) end
    end
    function obj:open() call(domain, svc.open, { entity_id = id }, id) end
    function obj:close() call(domain, svc.close, { entity_id = id }, id) end
    function obj:stop() call(domain, svc.stop, { entity_id = id }, id) end
    function obj:setPosition(p)
        p = num(p)
        if not p then return end
        p = clamp(round(p), 0, 100)
        if num(self:_attr("current_position")) == nil then
            if p >= 50 then self:open() else self:close() end
            return
        end
        call(domain, svc.pos, { entity_id = id, position = p }, id)
    end
    function obj:set(_, v) self:setPosition(v) end
    return obj
end

-- A fan: the value is the speed 0-100 (0 off)
function kinds.fan(id)
    local obj = newBase(id)
    local function hasSpeed()
        local f = num(obj:_attr("supported_features"))
        return f ~= nil and f % 2 == 1 -- SET_SPEED
    end
    function obj:isOn() return self:_state() == "on" end
    function obj:getSpeed() return self._value or 0 end
    function obj:_refresh()
        local st = self:_state()
        if st == "off" then self:_update(0)
        elseif st == "on" then
            local p = num(self:_attr("percentage"))
            self:_update(p and clamp(round(p), 1, 100) or 100)
        end
    end
    function obj:switchOn() call("fan", "turn_on", { entity_id = id }, id) end
    function obj:switchOff() call("fan", "turn_off", { entity_id = id }, id) end
    function obj:toggle() call("fan", "toggle", { entity_id = id }, id) end
    function obj:setPreset(m) call("fan", "set_preset_mode", { entity_id = id, preset_mode = tostring(m) }, id) end
    function obj:oscillate(on) call("fan", "oscillate", { entity_id = id, oscillating = isOnValue(on) }, id) end
    function obj:setSpeed(p)
        p = num(p)
        if not p then return end
        if p <= 0 then self:switchOff() return end
        if hasSpeed() then
            call("fan", "set_percentage", { entity_id = id, percentage = clamp(round(p), 1, 100) }, id)
        else
            self:switchOn()
        end
    end
    function obj:set(_, v)
        if v == "ON" or v == true then self:switchOn() elseif v == "OFF" or v == false then self:switchOff()
        else self:setSpeed(v) end
    end
    function obj:setValue(v) self:set(nil, v) end
    return obj
end

-- A thermostat: getValue is the room's temperature, the setpoint is changed
function kinds.climate(id)
    local obj = newBase(id)
    function obj:getTarget() return num(self:_attr("temperature")) end
    function obj:getSetpoint() return self:getTarget() end
    function obj:getState()
        local st = self:_state()
        if st == nil or st == "unavailable" then return nil end
        return st == "off" and 0 or 1
    end
    function obj:getHvacMode() return self:_state() end
    function obj:getDirection()
        local action = self:_attr("hvac_action")
        if action == "cooling" then return "cool" elseif action == "heating" then return "heat" end
        return self:_state() == "cool" and "cool" or "heat"
    end
    function obj:_refresh()
        local cur = num(self:_attr("current_temperature"))
        self:_updateSig(cur, table.concat({ tostring(cur), tostring(self:getTarget()), tostring(self:getState()),
            tostring(self:getDirection()) }, "|"))
    end
    function obj:setSetpoint(v)
        v = num(v)
        if v then call("climate", "set_temperature", { entity_id = id, temperature = v }, id) end
    end
    function obj:set(_, v) self:setSetpoint(v) end
    function obj:switchOn() call("climate", "turn_on", { entity_id = id }, id) end
    function obj:switchOff() call("climate", "turn_off", { entity_id = id }, id) end
    function obj:setMode(m) call("climate", "set_hvac_mode", { entity_id = id, hvac_mode = tostring(m) }, id) end
    function obj:getPreset() return self:_attr("preset_mode") end
    function obj:presets()
        local l = self:_attr("preset_modes")
        return type(l) == "table" and l or {}
    end
    function obj:setPreset(m) call("climate", "set_preset_mode", { entity_id = id, preset_mode = tostring(m) }, id) end
    function obj:setFanMode(m) call("climate", "set_fan_mode", { entity_id = id, fan_mode = tostring(m) }, id) end
    function obj:setSwingMode(m) call("climate", "set_swing_mode", { entity_id = id, swing_mode = tostring(m) }, id) end
    function obj:setHumidity(h)
        h = num(h)
        if h then call("climate", "set_humidity", { entity_id = id, humidity = clamp(round(h), 0, 100) }, id) end
    end
    return obj
end

-- A to-do list: the value is the number of open items; items(cb), add(text), complete(text), remove(text)
function kinds.todo(id)
    local obj = newBase(id)
    function obj:_refresh()
        local n = num(self:_state())
        if n then self:_update(n) end
    end
    readOnly(obj, "the count of open items")
    -- cb(list, err): { { summary = "mleko", status = "needs_action", ... }, ... }; status "needs_action" or "completed"
    function obj:items(cb, status)
        api("POST", "/api/services/todo/get_items?return_response", { entity_id = id, status = { status or "needs_action" } },
            function(res, err)
                if err then cb(nil, err) return end
                local r = type(res) == "table" and res.service_response
                local entry = type(r) == "table" and r[id]
                cb(type(entry) == "table" and entry.items or {})
            end)
    end
    function obj:add(item) call("todo", "add_item", { entity_id = id, item = tostring(item) }, id) end
    function obj:complete(item) call("todo", "update_item", { entity_id = id, item = tostring(item), status = "completed" }, id) end
    function obj:reopen(item) call("todo", "update_item", { entity_id = id, item = tostring(item), status = "needs_action" }, id) end
    function obj:remove(item) call("todo", "remove_item", { entity_id = id, item = tostring(item) }, id) end
    return obj
end

-- A calendar: 1 while an event is on; events(days, cb) lists the coming ones
function kinds.calendar(id)
    local obj = newBase(id)
    function obj:_refresh()
        local st = self:_state()
        if st == "on" then self:_update(1) elseif st == "off" then self:_update(0) end
    end
    readOnly(obj, "a calendar")
    -- the event now or next, as Home Assistant reports it: message, start_time, end_time, location
    function obj:getEvent()
        return { message = self:_attr("message"), start_time = self:_attr("start_time"),
            end_time = self:_attr("end_time"), location = self:_attr("location"), all_day = self:_attr("all_day") }
    end
    -- cb(list, err): { { summary = "...", start = { dateTime = "..." }, ["end"] = {...} }, ... }
    function obj:events(days, cb)
        local base = baseUrl()
        if not base then cb(nil, "no address") return end
        local now = os.time()
        local function iso(t) return os.date("!%Y-%m-%dT%H:%M:%SZ", t) end
        local url = plugin:url(base .. "/api/calendars/" .. id, { start = iso(now), ["end"] = iso(now + (num(days) or 7) * 86400) })
        api("GET", url, nil, function(res, err)
            if err then cb(nil, err) return end
            cb(type(res) == "table" and res or {})
        end)
    end
    return obj
end

-- A camera: the value is the address of its current picture (Home Assistant puts a token in it
-- that changes now and then), so onChange tells when to register it again. The wizard writes
-- Camera.register(id, { url = ... }) for the vclu app. snapshot(cb) gives the picture itself
-- (cb(bytes, err)), snapshotBase64(cb) the same for a data URI.
function kinds.camera(id)
    local obj = newBase(id)
    function obj:getUrl() return self._value end
    function obj:_refresh()
        local pic, base = self:_attr("entity_picture"), baseUrl()
        if type(pic) == "string" and pic ~= "" and base then
            self:_update(pic:match("^https?://") and pic or (base .. pic))
        end
    end
    readOnly(obj, "a camera")
    function obj:snapshot(cb)
        local base, token = baseUrl(), plugin:secret("token")
        if not base or not token or token == "" then cb(nil, "no address or token") return end
        plugin:httpRequest({
            url = base .. "/api/camera_proxy/" .. id, method = "GET",
            headers = { Authorization = plugin:bearerAuth(token) }, timeout = HTTP_TIMEOUT,
        }, function(resp)
            local status = tonumber(resp.status) or 0
            if resp.err or status < 200 or status >= 300 then cb(nil, troubleOf(resp)) return end
            cb(resp.body)
        end)
    end
    function obj:snapshotBase64(cb)
        self:snapshot(function(bytes, err)
            if not bytes then cb(nil, err) return end
            cb(Crypto.toBase64(bytes))
        end)
    end
    return obj
end

-- A media player: 1 when it is on (not off, standby or unavailable), plus playback and volume
function kinds.media(id)
    local obj = newBase(id)
    function obj:_refresh()
        local st = self:_state()
        if st == nil or st == "unavailable" or st == "unknown" then return end
        self:_update((st == "off" or st == "standby") and 0 or 1)
    end
    function obj:isOn() return self._value == 1 end
    function obj:getPlayback() return self:_state() end -- playing, paused, idle...
    function obj:getVolume()
        local v = num(self:_attr("volume_level"))
        return v and round(v * 100) or nil
    end
    local function svc(name, data)
        data = data or {}
        data.entity_id = id
        call("media_player", name, data, id)
    end
    function obj:switchOn() svc("turn_on") end
    function obj:switchOff() svc("turn_off") end
    function obj:toggle() svc("toggle") end
    function obj:play() svc("media_play") end
    function obj:pause() svc("media_pause") end
    function obj:playPause() svc("media_play_pause") end
    function obj:stop() svc("media_stop") end
    function obj:next() svc("media_next_track") end
    function obj:previous() svc("media_previous_track") end
    function obj:setVolume(p)
        p = num(p)
        if p then svc("volume_set", { volume_level = clamp(p, 0, 100) / 100 }) end
    end
    function obj:set(_, v) if isOnValue(v) then self:switchOn() else self:switchOff() end end
    function obj:setValue(v) self:set(nil, v) end
    return obj
end

-- A scene, script or button: expose(obj, "scene")
function kinds.scene(id)
    local obj = newBase(id)
    local domain = domainOf(id)
    function obj:get() return nil end
    function obj:_refresh() end
    function obj:execute()
        local r = RUN[domain]
        if domain == "automation" then call("automation", "trigger", { entity_id = id }, id)
        elseif r then call(r[1], r[2], { entity_id = id }, id) end
    end
    obj.trigger = obj.execute
    return obj
end

--------------------------------------------------------------------------------
-- Push: Home Assistant's WebSocket, state_changed events
--------------------------------------------------------------------------------

local push = { conn = nil, gen = 0, open = false, backoff = 2, retry = nil, off = false, nextId = 2 }

local function closePush()
    push.gen = push.gen + 1
    push.open = false
    if push.retry then plugin:clearTimer(push.retry) push.retry = nil end
    if push.conn then
        local c = push.conn
        push.conn = nil
        pcall(function() c:close() end)
    end
end

local startPush

-- subscribe to the events modules asked for with onEvent (after every sign-in)
local function subscribeEvents()
    if not (push.open and push.conn) then return end
    for eventType, sub in pairs(eventSubs) do
        if not sub.subscribed then
            sub.subscribed = true
            push.nextId = push.nextId + 1
            push.conn:send(JSON:encode({ id = push.nextId, type = "subscribe_events", event_type = eventType }))
        end
    end
end

local function retryPush()
    if push.retry or push.off then return end
    push.retry = plugin:setTimeout(push.backoff * 1000, function()
        push.retry = nil
        startPush()
    end)
    push.backoff = math.min(push.backoff * 2, 300)
end

startPush = function()
    if push.conn or push.off or not settings.push then return end
    local base, token = baseUrl(), plugin:secret("token")
    if not base or not token or token == "" then return end
    local url = (base:gsub("^http", "ws")) .. "/api/websocket" -- http -> ws, https -> wss
    push.gen = push.gen + 1
    local gen = push.gen
    local conn, err = plugin:websocket(url)
    if not conn then
        plugin:log("warn", "WebSocket of Home Assistant not opened (" .. tostring(err) .. "), reading only")
        retryPush()
        return
    end
    if type(conn.send) ~= "function" then
        -- this vclu cannot send over a WebSocket, so it cannot sign in: reading only
        push.off = true
        pcall(function() conn:close() end)
        plugin:log("info", "this vclu cannot send over a WebSocket: changes come with the read")
        return
    end
    push.conn = conn
    local function send(t) conn:send(JSON:encode(t)) end
    conn:onMessage(function(data)
        if gen ~= push.gen then return end
        local m = decode(data)
        if type(m) ~= "table" then return end
        if m.type == "auth_required" then
            send({ type = "auth", access_token = token })
        elseif m.type == "auth_ok" then
            push.open, push.backoff = true, 2
            for _, sub in pairs(eventSubs) do sub.subscribed = false end
            send({ id = 1, type = "subscribe_events", event_type = "state_changed" })
            subscribeEvents()
            plugin:log("info", "Home Assistant: changes arrive at once")
        elseif m.type == "auth_invalid" then
            push.off = true -- the token is refused: the read says it too
            plugin:log("warn", "Home Assistant refused the token over the WebSocket")
        elseif m.type == "event" and type(m.event) == "table" and type(m.event.data) == "table" then
            local new = m.event.data.new_state
            if m.event.event_type == "state_changed" then
                if type(new) == "table" and type(new.entity_id) == "string" and objs[new.entity_id] then
                    applyState(new)
                end
            else
                local sub = eventSubs[m.event.event_type]
                for _, cb in ipairs(sub and sub.cbs or {}) do
                    local ok, err = pcall(cb, m.event.data, m.event)
                    if not ok then plugin:log("warn", "onEvent " .. tostring(m.event.event_type) .. ": " .. tostring(err)) end
                end
            end
        end
    end)
    conn:onClose(function()
        if gen ~= push.gen then return end
        push.conn, push.open = nil, false
        for _, sub in pairs(eventSubs) do sub.subscribed = false end
        retryPush()
    end)
end

--------------------------------------------------------------------------------
-- Polling
--------------------------------------------------------------------------------

local function ensureRunning()
    if poller then return end
    poller = plugin:poller("ha_poll", {
        interval = settings.interval * 1000,
        immediate = true,
        timeout = 25000,
        onTick = function(done)
            fetchStates(function(list, err)
                if not list then done(nil, err) return end
                lastError = nil
                for _, s in ipairs(list) do applyState(s) end
                startPush()
                done(list)
            end)
        end,
        onError = function(err)
            err = tostring(err)
            if err ~= lastError then
                lastError = err
                plugin:log("warn", "no answer from Home Assistant (" .. err .. ")")
            end
        end,
    })
    poller:start()
end

--- An entity of Home Assistant as an object for expose.
-- @param entityId string "light.salon"; "light.salon#battery_level" reads an attribute (a number or, with kind = "text", a text)
-- @param opts table|nil { kind = "switch"|"light"|"number"|"setpoint"|"binary"|"text"|"cover"|"fan"|"climate"|"media"|"scene" };
--   without it the kind follows from the domain (a sensor is a number: use kind = "text" for a text)
function plugin:entity(entityId, opts)
    local base, attr
    if type(entityId) == "string" then
        base, attr = entityId:match("^([%w_]+%.[%w_]+)#([%w_]+)$")
        if not base and entityId:match("^[%w_]+%.[%w_]+$") then base = entityId end
    end
    if not base then
        error("entity(entityId[, opts]): the id of an entity as text, e.g. \"light.salon\" or \"climate.salon#current_humidity\"", 2)
    end
    opts = type(opts) == "table" and opts or {}
    if attr then opts.kind = opts.kind or "number" end
    local obj = byKey[entityId]
    if not obj then
        local kind = opts.kind or DOMAIN_KIND[domainOf(base)]
        if kind == "setpoint" then kind, opts.writable = "number", true end
        local make = kinds[kind]
        if not make then error("entity: no kind for '" .. entityId .. "', give opts.kind", 2) end
        obj = make(base, opts)
        obj._name, obj._attrName = entityId, attr
        byKey[entityId] = obj
        local list = objs[base]
        if not list then list = {} objs[base] = list end
        list[#list + 1] = obj
        if states[base] then obj:_refresh() end
    end
    ensureRunning()
    return obj
end

--- The state of an entity as Home Assistant reports it, or nil: { state = "on", attributes = { ... } }
function plugin:entityState(entityId)
    return states[entityId]
end

--- Calls a service of Home Assistant: ha:call("light.turn_on", { entity_id = "light.salon", brightness_pct = 30 })
-- @param done function|nil called with (true) or (false, error)
function plugin:call(service, data, done)
    local domain, name = tostring(service):match("^([%w_]+)%.([%w_]+)$")
    if not domain then error("call(service, data): the service as \"domain.name\", e.g. \"light.turn_on\"", 2) end
    api("POST", "/api/services/" .. domain .. "/" .. name, type(data) == "table" and data or {}, function(res, err)
        if err then
            plugin:log("warn", service .. ": " .. tostring(err))
        elseif type(res) == "table" then
            for _, st in ipairs(res) do applyState(st) end
        end
        if done then done(err == nil, err) end
    end)
end

--- Fires an event on Home Assistant's bus: ha:fireEvent("vclu_alarm", { zone = "garaz" })
function plugin:fireEvent(eventType, data, done)
    if type(eventType) ~= "string" or not eventType:match("^[%w_]+$") then
        error("fireEvent(eventType, data): the type as text, e.g. \"vclu_alarm\"", 2)
    end
    api("POST", "/api/events/" .. eventType, type(data) == "table" and data or {}, function(_, err)
        if err then plugin:log("warn", "event " .. eventType .. ": " .. tostring(err)) end
        if done then done(err == nil, err) end
    end)
end

--- Runs cb(data) for every event of this type on Home Assistant's bus (needs the WebSocket).
-- @return function that stops it
function plugin:onEvent(eventType, cb)
    if type(eventType) ~= "string" or type(cb) ~= "function" then error("onEvent(eventType, callback)", 2) end
    if not settings.push or push.off then
        plugin:log("warn", "onEvent " .. eventType .. ": events need the WebSocket (setting 'Instant changes')")
    end
    local sub = eventSubs[eventType]
    if not sub then sub = { cbs = {}, subscribed = false } eventSubs[eventType] = sub end
    sub.cbs[#sub.cbs + 1] = cb
    ensureRunning()
    subscribeEvents()
    return function()
        for i, c in ipairs(sub.cbs) do
            if c == cb then table.remove(sub.cbs, i) return end
        end
    end
end

-- an agent or the assistant calls a service; the manifest asks the user to confirm it
if type(plugin.action) == "function" then
    plugin:action("call", function(p)
        local service = type(p) == "table" and tostring(p.service or "") or ""
        if not service:match("^[%w_]+%.[%w_]+$") then return nil, "service: e.g. light.turn_on" end
        local data = {}
        if type(p.data) == "string" and p.data ~= "" then
            data = decode(p.data)
            if type(data) ~= "table" then return nil, "data: JSON object, e.g. {\"brightness_pct\": 30}" end
        end
        if type(p.entity_id) == "string" and p.entity_id ~= "" then data.entity_id = p.entity_id end
        plugin:call(service, data)
        return { text = "Wywołano " .. service .. " w Home Assistancie." }
    end)
end

plugin:onInit(function(cfg)
    settings.url = tostring(cfg.url or "")
    settings.domains = tostring(cfg.domains or "")
    settings.areas = tostring(cfg.areas or "")
    settings.labels = tostring(cfg.labels or "")
    settings.interval = math.max(3, plugin:coerceNumber(cfg.interval, 10))
    settings.push = cfg.push ~= false
end)

plugin:onCleanup(function()
    if poller then poller:stop() end
    poller = nil
    closePush()
    push.off = false
    for _, t in pairs(timers) do plugin:clearTimer(t) end
    timers = {}
    states, objs, byKey, eventSubs = {}, {}, {}, {}
end)

--------------------------------------------------------------------------------
-- Wizard: the entities
--------------------------------------------------------------------------------

-- the area of every entity that has one, in one template; areas are a bonus
local AREA_TEMPLATE = "{% set ns = namespace(r=[]) %}{% for s in states %}{% set a = area_name(s.entity_id) %}"
    .. "{% if a %}{% set ns.r = ns.r + [[s.entity_id, a]] %}{% endif %}{% endfor %}{{ ns.r | tojson }}"

local function fetchAreas(cb)
    api("POST", "/api/template", { template = AREA_TEMPLATE }, function(res, err)
        if type(res) == "string" then res = decode(res) end
        local map = {}
        if type(res) == "table" then
            for _, pair in ipairs(res) do
                if type(pair) == "table" and type(pair[1]) == "string" then map[pair[1]] = tostring(pair[2]) end
            end
        else
            plugin:log("warn", "areas: " .. tostring(err or "unexpected answer"))
        end
        cb(map)
    end)
end

-- the labels of every entity (its own and its device's) that has any, as names; labels are a bonus
local LABEL_TEMPLATE = "{% set ns = namespace(r=[]) %}{% for s in states %}{% set d = device_id(s.entity_id) %}"
    .. "{% set l = labels(s.entity_id) | list + (labels(d) | list if d else []) %}"
    .. "{% if l %}{% set ns.r = ns.r + [[s.entity_id, l | map('label_name') | list]] %}{% endif %}{% endfor %}{{ ns.r | tojson }}"

local function fetchLabels(cb)
    api("POST", "/api/template", { template = LABEL_TEMPLATE }, function(res, err)
        if type(res) == "string" then res = decode(res) end
        if type(res) ~= "table" then cb(nil, err or "unexpected answer") return end
        local map = {}
        for _, pair in ipairs(res) do
            if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "table" then
                map[pair[1]] = pair[2]
            end
        end
        cb(map)
    end)
end

-- "Salon, Kuchnia" -> { salon = true, kuchnia = true }, or nil for an empty text
local function listSet(text)
    local set, any = {}, false
    for w in tostring(text or ""):gmatch("[^,]+") do
        w = w:match("^%s*(.-)%s*$"):lower()
        if w ~= "" then set[w] = true any = true end
    end
    return any and set or nil
end

local function wantedDomains(cfg)
    local set, any = {}, false
    for d in tostring(cfg.domains or settings.domains or ""):gmatch("[^,%s]+") do
        set[d:lower()] = true
        any = true
    end
    return any and set or nil
end

-- the row of the wizard for one state, or nil
local function rowOf(s, areas, wanted)
    local id = s.entity_id
    -- vclu's own objects, which Home Assistant got from vclu over MQTT (object_id vclu_…): taking
    -- them back would close a loop, and assigning one to its own Grenton object would be a circle
    if tostring(id):match("^[^%.]+%.vclu_") then return nil end
    local domain = domainOf(id)
    local kind = DOMAIN_KIND[domain]
    local attrs = type(s.attributes) == "table" and s.attributes or {}
    if not kind or (wanted and not wanted[domain]) or attrs.restored == true then return nil end

    local extra = { kind = kind }
    local expose = ({ switch = "switch", light = "light", cover = "cover", fan = "fan", climate = "climate",
        scene = "scene", media = "switch" })[kind]
    if kind == "number" then
        local unit, class = attrs.unit_of_measurement, attrs.device_class
        if type(unit) ~= "string" then unit = nil end
        if type(class) ~= "string" or class == "timestamp" or class == "date" or class == "enum" then class = nil end
        if unit or class or num(s.state) or attrs.state_class then
            expose = "number"
            extra.unit, extra.class = unit, class
            if type(attrs.state_class) == "string" then extra.sclass = attrs.state_class end
        else
            kind, expose, extra.kind = "text", "text", "text"
        end
    elseif kind == "setpoint" then
        expose = "number"
        if type(attrs.unit_of_measurement) == "string" then extra.unit = attrs.unit_of_measurement end
    elseif kind == "binary" then
        local class = type(attrs.device_class) == "string" and attrs.device_class or nil
        if domain ~= "binary_sensor" or class == "occupancy" or class == "presence" then expose = "occupancy"
        elseif class == "motion" or class == "moving" then expose = "motion"
        else expose, extra.class = "binary_sensor", class end
    elseif kind == "text" then
        expose = "text"
    elseif kind == "todo" then
        expose = "number"
        extra.sclass = "measurement"
    elseif kind == "calendar" then
        expose = "binary_sensor"
    elseif kind == "camera" then
        expose = "camera"
    elseif kind == "climate" then
        extra.min, extra.max = num(attrs.min_temp), num(attrs.max_temp)
    end

    -- texts and raw trackers are rarely wanted: listed, but not exposed until chosen
    if kind == "text" or domain == "device_tracker" then expose = "none" end

    local name = type(attrs.friendly_name) == "string" and attrs.friendly_name or id
    return {
        id = slug(id), entity = id, name = name, area = areas[id] or "", expose = expose,
        gtype = "auto", extra = JSON:encode(extra),
    }, DOMAIN_ORDER[domain] or 99
end

-- the battery of a device that reports it as an attribute (a light, a lock, a cover...)
local function batteryRow(s, row)
    local attrs = type(s.attributes) == "table" and s.attributes or {}
    if domainOf(s.entity_id) == "sensor" or num(attrs.battery_level) == nil then return nil end
    return {
        id = slug(s.entity_id) .. "_battery", entity = s.entity_id .. "#battery_level", name = row.name .. " bateria",
        area = row.area, expose = "none", gtype = "auto",
        extra = JSON:encode({ kind = "number", attr = "battery_level", unit = "%", class = "battery", sclass = "measurement" }),
    }
end

plugin:discover(function(cfg, done)
    settings.url = tostring(cfg.url or settings.url or "")
    local wantAreas, wantLabels = listSet(cfg.areas or settings.areas), listSet(cfg.labels or settings.labels)
    fetchStates(function(list, err)
        if not list then done(nil, tostring(err)) return end
        fetchAreas(function(areas)
          local function build(labels)
            local wanted = wantedDomains(cfg)
            local items = {}
            for _, s in ipairs(list) do
                if type(s) == "table" and type(s.entity_id) == "string" then
                    local row, order = rowOf(s, areas, wanted)
                    local keep = row ~= nil
                    if keep and wantAreas then keep = wantAreas[tostring(areas[s.entity_id] or ""):lower()] == true end
                    if keep and wantLabels then
                        keep = false
                        for _, name in ipairs(labels[s.entity_id] or {}) do
                            if wantLabels[tostring(name):lower()] then keep = true end
                        end
                    end
                    if keep then
                        items[#items + 1] = { row = row, order = order }
                        local battery = batteryRow(s, row)
                        if battery then items[#items + 1] = { row = battery, order = 17 } end
                    end
                end
            end
            table.sort(items, function(a, b)
                if a.order ~= b.order then return a.order < b.order end
                return a.row.entity < b.row.entity
            end)
            local rows, used = {}, {}
            for _, it in ipairs(items) do
                local r = it.row
                local base, n = r.id, 1
                while used[r.id] do n = n + 1 r.id = base .. "_" .. n end
                used[r.id] = true
                rows[#rows + 1] = r
            end
            if #rows > MAX_ROWS then
                plugin:log("warn", #rows .. " entities: the first " .. MAX_ROWS .. " are listed, narrow it down with the domains setting")
                for i = #rows, MAX_ROWS + 1, -1 do rows[i] = nil end
            end
            if #rows == 0 then
                done(nil, "Nie znaleziono encji, które wtyczka obsługuje (sprawdź filtry: domeny, pomieszczenia, etykiety)")
            else
                done(rows)
            end
          end
          if wantLabels then
              fetchLabels(function(labels, lerr)
                  if not labels then
                      done(nil, "Nie udało się pobrać etykiet z Home Assistanta (potrzebna wersja 2024.4 lub nowsza): " .. tostring(lerr))
                      return
                  end
                  build(labels)
              end)
          else
              build({})
          end
        end)
    end)
end)

--------------------------------------------------------------------------------
-- Wizard: the module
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

-- a camera's id for the app: vclu takes up to 32 characters. A longer one loses "camera_",
-- then its end for a number counted from the whole id, the same at every run of the wizard
local function cameraId(id, used)
    local out = id
    if #out > 32 then out = id:gsub("^camera_", "") end
    if #out > 32 or used[out] then
        local n = 0
        for j = 1, #id do n = (n * 31 + id:byte(j)) % 99991 end
        out = out:sub(1, 26) .. "_" .. n
    end
    used[out] = true
    return out
end

plugin:moduleCode(function(cfg, rows)
    local mqttBack = type(cfg) == "table" and cfg.mqttBack == true
    local out = {
        "local ha = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not ha then return end",
        "",
    }
    local seen, cams = {}, {}
    for i, r in ipairs(rows) do
        local grenton = type(r.grenton) == "string" and r.grenton:match("^%s*(.-)%s*$") or ""
        -- a row is wanted when it is exposed, or assigned to a Grenton object (or both)
        if (r.expose and r.expose ~= "none") or grenton ~= "" then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            local v = "e" .. i
            local area = (r.area and r.area ~= "") and (", area = " .. q(r.area)) or ""
            local info = decode(r.extra) or {}
            local kind = info.kind or DOMAIN_KIND[domainOf(r.entity)] or "switch"
            local opts = { kind = kind }
            local label = (tostring(r.name):gsub("%s+", " "))

            -- a block per entity: Lua allows 200 local variables at a time, two an entity ran out at 100
            local from = #out + 1
            out[from] = "do"
            out[#out + 1] = string.format("local %s = ha:entity(%s, %s) -- %s", v, q(r.entity), lit(opts), label)

            if r.expose == "camera" then
                -- the vclu app shows it: registered with the address that has Home Assistant's token, again when it changes
                local cam = q(cameraId(id, cams))
                out[#out + 1] = "if Camera then"
                out[#out + 1] = string.format("    local function reg%d() local u = %s:getUrl() if u then Camera.register(%s, { url = u }) end end", i, v, cam)
                out[#out + 1] = string.format("    reg%d()\n    %s:onChange(reg%d)", i, v, i)
                out[#out + 1] = "end"
            end

            local o = { "path = " .. q("ha." .. id), "name = " .. q(r.name) }
            if r.expose == "number" then
                local reading = kind == "number" or kind == "todo"
                if reading then o[#o + 1] = "readonly = true" end
                if info.unit then o[#o + 1] = "unit = " .. q(info.unit) end
                if reading then
                    if info.class then o[#o + 1] = "device_class = " .. q(info.class) end
                    o[#o + 1] = "state_class = " .. q(info.sclass or "measurement")
                end
            elseif r.expose == "binary_sensor" and info.class then
                o[#o + 1] = "device_class = " .. q(info.class)
            elseif r.expose == "climate" then
                if info.min then o[#o + 1] = "min = " .. tostring(info.min) end
                if info.max then o[#o + 1] = "max = " .. tostring(info.max) end
            elseif r.expose == "text" then
                o[#o + 1] = "readonly = true"
            end
            if r.expose and r.expose ~= "none" and r.expose ~= "camera" then
                -- a temperature or a humidity as that kind: rooms, dashboards, the Smart Panel and
                -- HomeKit count it, as a number with the class they do not
                local as = r.expose
                if as == "number" and (kind == "number") and (info.class == "temperature" or info.class == "humidity") then
                    as = info.class
                end
                local call = string.format("expose(%s, %s, { %s%s })", v, q(as), table.concat(o, ", "), area)
                if mqttBack then
                    out[#out + 1] = call
                else
                    -- the entity is in Home Assistant already: not to MQTT, or it comes back as a copy
                    local h = "h" .. i
                    out[#out + 1] = string.format("local %s = %s", h, call)
                    out[#out + 1] = string.format("if %s and %s.homekitOnly then %s:homekitOnly() end", h, h, h)
                end
            end

            if grenton ~= "" then
                if kind == "scene" or kind == "climate" or kind == "text" or kind == "camera" then
                    out[#out + 1] = "-- " .. label .. ": the Grenton assignment is not done for " .. kind
                        .. " (a scene, a thermostat or a text)"
                else
                    -- a reading goes one way; what can be set goes both ways, starting from the entity's state
                    local g = "g" .. i
                    local missing = q("home-assistant: no Grenton object " .. grenton)
                    out[#out + 1] = string.format("local %s = _:get(%s)", g, q(grenton))
                    if kind == "binary" or kind == "number" or kind == "todo" or kind == "calendar"
                        or ONE_WAY[domainOf(r.entity)] then
                        out[#out + 1] = string.format("if %s then bind(%s, %s, { oneWay = true }) else print(%s) end",
                            g, v, g, missing)
                    else
                        local conv = ""
                        local native = (kind == "light" and "fraction") or ((kind == "fan" or kind == "cover") and "percent") or nil
                        local gt = tostring(r.gtype or "auto")
                        if native and gt ~= "auto" then
                            local toG, toE -- the entity's value to Grenton's and back
                            if gt == "onoff" then
                                toG = "(v > 0) and 1 or 0"
                                toE = native == "fraction" and "v" or "(v > 0) and 100 or 0"
                            elseif gt == "fraction" then
                                toG = native == "fraction" and "v" or "v / 100"
                                toE = native == "fraction" and "v" or "v * 100"
                            elseif gt == "percent" then
                                toG = native == "fraction" and "v * 100" or "v"
                                toE = native == "fraction" and "v / 100" or "v"
                            elseif gt == "percent_inv" then
                                toG = native == "fraction" and "100 - v * 100" or "100 - v"
                                toE = native == "fraction" and "(100 - v) / 100" or "100 - v"
                            end
                            if toG then
                                -- bind(grenton, entity): map goes from the first to the second, unmap back
                                conv = string.format(", map = function(v) return %s end, unmap = function(v) return %s end", toE, toG)
                            end
                        end
                        out[#out + 1] = string.format("if %s then bind(%s, %s, { initial = %s%s }) else print(%s) end",
                            g, g, v, v, conv, missing)
                    end
                end
            end
            out[#out + 1] = "end\n"
            -- one text per entity: table.concat of thousands of lines overflows vclu's Lua registry
            local block = table.concat(out, "\n", from)
            for j = #out, from, -1 do out[j] = nil end
            out[from] = block
        end
    end
    return table.concat(out, "\n")
end)

return plugin

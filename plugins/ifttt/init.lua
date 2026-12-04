--[[
    IFTTT plugin for vCLU (API 2)

    vCLU -> IFTTT: the Webhooks trigger "Receive a web request" (maker.ifttt.com).
    IFTTT -> vCLU: a plugin cannot take HTTP requests, so the Applet's "Make a web request"
    publishes to a secret ntfy.sh topic and the plugin listens to it over a WebSocket.
    Nothing is opened on the router.

        local ifttt = Plugin.getPlugin("@vonxavier/ifttt")
        ifttt:send("pralka_skonczyla", "Pralka", 1)
        ifttt:onCommand("brama", function(value) _:get("CLU123.DOU0001"):switchOn(1000) end)
]]

local plugin = Plugin:new("ifttt", {
    name = "IFTTT",
    version = "0.2.0",
    description = "IFTTT Webhooks: send events, receive commands through ntfy.sh"
})
if type(plugin.has) ~= "function" then
    error("@vonxavier/ifttt needs vclu 1.13 or newer", 0)
end

local IFTTT = "https://maker.ifttt.com/trigger/"
local NTFY = "wss://ntfy.sh/"

local SEND_PER_MINUTE = 30      -- a loop in an automation must not flood IFTTT
local RECEIVE_PER_MINUTE = 30
local MIN_TOKEN = 12
local DAILY_DEFAULT = 5         -- every Applet run costs IFTTT credits; the free plan has few
local SILENCE_LIMIT = 180       -- s; ntfy sends a keepalive well within this
local BACKOFF_MIN, BACKOFF_MAX = 5, 300

local handlers = {}             -- command -> list of functions
local anyHandlers = {}
local sentAt, receivedAt = {}, {}
local daily = { limit = DAILY_DEFAULT, day = nil, count = 0 }  -- in memory: a restart zeroes it
local seen, seenOrder = {}, {}
local state = { listening = false, connected = false, sent = 0, received = 0, rejected = 0,
    lastError = nil, lastCommand = nil }
local link = { ws = nil, generation = 0, backoff = BACKOFF_MIN, lastSeen = 0, retry = nil, watchdog = nil }

local function fail(text)
    state.lastError = text
    plugin:log("warn", text)
    return nil, text
end

-- true when one more fits into the last 60 seconds
local function allow(times, limit)
    local now = os.time()
    while times[1] and now - times[1] >= 60 do table.remove(times, 1) end
    if #times >= limit then return false end
    times[#times + 1] = now
    return true
end

local function today()
    local day = os.date("%Y-%m-%d", os.time())
    if daily.day ~= day then daily.day, daily.count = day, 0 end
    return daily.count
end

local function validName(s)
    return type(s) == "string" and #s <= 128 and s:match("^[%w_%-]+$") ~= nil
end

--------------------------------------------------------------------------------
-- SEND: vCLU -> IFTTT
--------------------------------------------------------------------------------

local function post(path, body, done)
    local function finish(ok, err)
        if done then
            local called, cerr = pcall(done, ok, err)
            if not called then plugin:log("warn", "send callback: " .. tostring(cerr)) end
        end
    end
    local key = plugin:secret("key")
    if not key or key == "" then
        local _, err = fail("brak klucza Webhooks (uzupelnij go w konfiguracji wtyczki)")
        finish(false, err)
        return nil, err
    end
    if daily.limit > 0 and today() >= daily.limit then
        local _, err = fail("dzienny limit wysylek (" .. daily.limit .. ") wyczerpany, pomijam")
        finish(false, err)
        return nil, err
    end
    if not allow(sentAt, SEND_PER_MINUTE) then
        local _, err = fail("za duzo zdarzen (limit " .. SEND_PER_MINUTE .. " na minute), pomijam")
        finish(false, err)
        return nil, err
    end
    local request = { url = IFTTT .. path .. "/with/key/" .. key, method = "POST", timeout = 10000,
        parseJson = "never" }
    if body then request.json = body end
    today()
    daily.count = daily.count + 1
    -- no retry: a repeated POST would run the Applet twice
    plugin:httpRequest(request, function(resp)
        if resp.err or not resp.ok then
            local why = resp.status == 401 and "IFTTT odrzucil klucz Webhooks"
                or ("IFTTT: HTTP " .. tostring(resp.status) .. " " .. tostring(resp.err or ""))
            fail(why)
            finish(false, why)
            return
        end
        state.sent = state.sent + 1
        state.lastError = nil
        finish(true)
    end)
    return true
end

--- Fire the Webhooks trigger "Receive a web request" for event.
-- @param event string the Applet's Event Name (letters, digits, _ and -)
-- @param value1, value2, value3 optional ingredients
-- @param done optional function(ok, err), the last argument when it is a function
-- @return true when the request went out, else nil, error
function plugin:send(event, value1, value2, value3, done)
    -- "done" may follow fewer than three values
    if type(value1) == "function" then done, value1 = value1, nil
    elseif type(value2) == "function" then done, value2 = value2, nil
    elseif type(value3) == "function" then done, value3 = value3, nil end
    if not validName(event) then return fail("zla nazwa zdarzenia: " .. tostring(event)) end
    local body = {}
    if value1 ~= nil then body.value1 = tostring(value1) end
    if value2 ~= nil then body.value2 = tostring(value2) end
    if value3 ~= nil then body.value3 = tostring(value3) end
    if next(body) == nil then body = nil end
    return post(event, body, done)
end

--- Fire the trigger "Receive a web request with a JSON payload" with any table.
function plugin:sendJson(event, data, done)
    if not validName(event) then return fail("zla nazwa zdarzenia: " .. tostring(event)) end
    if type(data) ~= "table" then return fail("sendJson: dane musza byc tabela") end
    return post(event .. "/json", data, done)
end

--------------------------------------------------------------------------------
-- RECEIVE: IFTTT -> ntfy.sh -> vCLU
--------------------------------------------------------------------------------

--- Run fn(value, command) when the command arrives. Returns a function that removes it.
function plugin:onCommand(command, fn)
    if not validName(command) then error("ifttt:onCommand: command is letters, digits, _ and -", 2) end
    if type(fn) ~= "function" then error("ifttt:onCommand: fn is a function", 2) end
    local key = command:lower()
    handlers[key] = handlers[key] or {}
    local list = handlers[key]
    list[#list + 1] = fn
    return function()
        for i, f in ipairs(list) do
            if f == fn then table.remove(list, i) return end
        end
    end
end

--- Run fn(command, value) for every accepted command.
function plugin:onAnyCommand(fn)
    if type(fn) ~= "function" then error("ifttt:onAnyCommand: fn is a function", 2) end
    anyHandlers[#anyHandlers + 1] = fn
end

local function run(fn, a, b)
    local ok, err = pcall(fn, a, b)
    if not ok then plugin:log("error", "command handler: " .. tostring(err)) end
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- {"token": "...", "command": "...", "value": "..."} or "token command value"
local function parseCommand(text)
    text = trim(text)
    if text:sub(1, 1) == "{" then
        local data = plugin:decodeJson(text)
        if type(data) ~= "table" then return nil end
        local value = data.value
        if value ~= nil then value = tostring(value) end
        return data.token, data.command, value
    end
    local token, command, value = text:match("^(%S+)%s+(%S+)%s*(.*)$")
    if value == "" then value = nil end
    return token, command, value
end

local function reject(why)
    state.rejected = state.rejected + 1
    plugin:log("warn", "odrzucono wiadomosc: " .. why)
end

local function remember(id)
    seen[id] = true
    seenOrder[#seenOrder + 1] = id
    if #seenOrder > 50 then seen[table.remove(seenOrder, 1)] = nil end
end

local function onFrame(data)
    local msg = plugin:decodeJson(data)
    if type(msg) ~= "table" or msg.event ~= "message" or type(msg.message) ~= "string" then return end
    if msg.id then
        if seen[msg.id] then return end
        remember(msg.id)
    end
    if not allow(receivedAt, RECEIVE_PER_MINUTE) then return reject("za duzo wiadomosci") end
    local token, command, value = parseCommand(msg.message)
    local expected = plugin:secret("token")
    -- the message itself is never logged: it carries the token
    if token ~= expected then return reject("zly token lub format") end
    if not validName(command) then return reject("brak lub zla nazwa polecenia") end
    command = command:lower()
    state.received = state.received + 1
    state.lastCommand = command
    plugin:log("info", "polecenie z IFTTT: " .. command)
    local list = handlers[command] or {}
    if #list == 0 and #anyHandlers == 0 then
        plugin:log("warn", "nic nie obsluguje polecenia " .. command)
    end
    for _, fn in ipairs(list) do run(fn, value, command) end
    for _, fn in ipairs(anyHandlers) do run(fn, command, value) end
end

local connect

local function scheduleReconnect(why)
    link.generation = link.generation + 1
    link.ws = nil
    state.connected = false
    if not state.listening then return end
    local wait = link.backoff
    link.backoff = math.min(wait * 2, BACKOFF_MAX)
    plugin:log("warn", "ntfy: " .. why .. ", ponawiam za " .. wait .. " s")
    link.retry = plugin:setTimeout(wait * 1000, function()
        link.retry = nil
        connect()
    end)
end

connect = function()
    link.generation = link.generation + 1
    local generation = link.generation
    local headers
    local access = plugin:secret("ntfyToken")
    if access and access ~= "" then headers = { Authorization = plugin:bearerAuth(access) } end
    link.lastSeen = os.time()
    local ws, err = plugin:websocket(NTFY .. plugin:secret("topic") .. "/ws", { headers = headers })
    if not ws then
        state.lastError = tostring(err)
        scheduleReconnect(tostring(err))
        return
    end
    link.ws = ws
    ws:onOpen(function()
        if generation ~= link.generation then return end
        link.backoff = BACKOFF_MIN
        link.lastSeen = os.time()
        state.connected = true
        state.lastError = nil
        plugin:log("info", "nasluchuje polecen z IFTTT")
    end)
    ws:onMessage(function(data)
        if generation ~= link.generation then return end
        link.lastSeen = os.time()
        onFrame(data)
    end)
    ws:onClose(function(code, reason)
        if generation ~= link.generation then return end
        state.lastError = "ntfy: " .. tostring(code) .. " " .. tostring(reason)
        scheduleReconnect("rozlaczono (" .. tostring(reason) .. ")")
    end)
end

local function stopListening()
    state.listening = false
    state.connected = false
    link.generation = link.generation + 1
    if link.retry then plugin:clearTimer(link.retry) end
    if link.watchdog then plugin:clearTimer(link.watchdog) end
    if link.ws then link.ws:close() end
    link.retry, link.watchdog, link.ws = nil, nil, nil
end

local function startListening()
    local topic, token = plugin:secret("topic"), plugin:secret("token")
    if not topic or not (#topic >= 16 and #topic <= 64 and topic:match("^[%w_%-]+$")) then
        return fail("temat ntfy: 16-64 znaki (litery, cyfry, _ i -); odbior wylaczony")
    end
    if not token or #token < MIN_TOKEN or token:find("%s") then
        return fail("token polecen: co najmniej " .. MIN_TOKEN .. " znakow bez spacji; odbior wylaczony")
    end
    state.listening = true
    link.backoff = BACKOFF_MIN
    connect()
    -- a connection that died silently never reports a close
    link.watchdog = plugin:setInterval(60000, function()
        if link.ws and os.time() - link.lastSeen > SILENCE_LIMIT then
            link.ws:close()
            scheduleReconnect("cisza na laczu")
        end
    end)
end

--------------------------------------------------------------------------------
-- STATE, ACTIONS, LIFECYCLE
--------------------------------------------------------------------------------

function plugin:getState()
    return { listening = state.listening, connected = state.connected, sent = state.sent,
        received = state.received, rejected = state.rejected, lastError = state.lastError,
        lastCommand = state.lastCommand, sentToday = today(), dailyLimit = daily.limit }
end

plugin:action("send", function(p)
    local ok, err = plugin:send(p.event, p.value1, p.value2, p.value3)
    if not ok then return nil, err end
    return { text = "Wyslano zdarzenie " .. p.event .. " do IFTTT." }
end)

plugin:action("status", function()
    return plugin:getState()
end)

plugin:onInit(function(cfg)
    cfg = cfg or {}
    daily.limit = tonumber(cfg.dailyLimit) or DAILY_DEFAULT
    stopListening()
    if plugin:coerceBool(cfg.receive, false) then startListening() end
end)

plugin:onCleanup(function()
    stopListening()
    handlers, anyHandlers = {}, {}
end)

--------------------------------------------------------------------------------
-- WIZARD: module code
--------------------------------------------------------------------------------

local BRIDGE = [==[
local ROZRUCH_S = 10     -- po starcie pomijamy zmiany (odczyt stanow z CLU)
local IMPULS_MS = 1000

local function log(level, text)
    Logger:getShared()[level](Logger:getShared(), "[IFTTT] " .. text)
end

-- Zapis z Object Managera "CLU->DOU" zamieniamy na "CLU.DOU".
local function obiekt(sciezka)
    sciezka = sciezka:gsub("%s", ""):gsub("%-%>", ".")
    local ok, o = pcall(function() return _:get(sciezka) end)
    if not ok or o == nil then
        log("warn", "nie znaleziono obiektu " .. sciezka .. ", sprawdz w Debug -> Registry")
        return nil
    end
    return o
end

local function wlaczony(v)
    return v ~= nil and v ~= false and v ~= 0 and v ~= "0"
end

local start = os.time()

local function wyslij(p)
    local o = obiekt(p.obiekt)
    if not o then return end
    local ostatni = o:getValue()
    o:onChange(function()
        local v = o:getValue()
        local poprzedni = ostatni
        ostatni = v
        if v == poprzedni or poprzedni == nil or os.time() - start < ROZRUCH_S then return end
        if p.kiedy == "on" and not (wlaczony(v) and not wlaczony(poprzedni)) then return end
        if p.kiedy == "off" and not (wlaczony(poprzedni) and not wlaczony(v)) then return end
        ifttt:send(p.nazwa, p.obiekt, v)  -- value1 = obiekt, value2 = stan
    end)
end

local function odbierz(p)
    if p.obiekt == "" then return end
    local o = obiekt(p.obiekt)
    if not o then return end
    ifttt:onCommand(p.nazwa, function(value)
        if p.akcja == "on" then o:switchOn()
        elseif p.akcja == "off" then o:switchOff()
        elseif p.akcja == "toggle" then o:toggle()
        elseif p.akcja == "pulse" then o:switchOn(IMPULS_MS)
        elseif p.akcja == "set" then
            local n = tonumber(value)
            if n then o:setValue(n) else log("warn", p.nazwa .. ": value nie jest liczba") end
        end
    end)
end

for _, p in ipairs(POWIAZANIA) do
    if p.kierunek == "wyslij" then wyslij(p) else odbierz(p) end
end
log("info", "uruchomiono, powiazan: " .. #POWIAZANIA)
]==]

local function q(s) return string.format("%q", tostring(s or "")) end

plugin:moduleCode(function(cfg, rows)
    rows = rows or (cfg and cfg.devices) or {}
    local out = {
        "local ifttt = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not ifttt then",
        '    Logger:getShared():warn("[IFTTT] plugin nie jest wczytany (Plugins -> Installed, ma byc enabled)")',
        "    return",
        "end",
        "",
        "-- wyslij: zmiana obiektu -> zdarzenie IFTTT; odbierz: polecenie z IFTTT -> obiekt",
        "local POWIAZANIA = {",
    }
    for _, r in ipairs(rows) do
        local receive = r.direction == "odbierz"
        out[#out + 1] = "    { kierunek = " .. q(receive and "odbierz" or "wyslij")
            .. ", nazwa = " .. q(r.name) .. ", obiekt = " .. q(r.object)
            .. (receive and (", akcja = " .. q(r.op or "toggle")) or (", kiedy = " .. q(r.when or "on")))
            .. " },"
    end
    out[#out + 1] = "}"
    out[#out + 1] = ""
    out[#out + 1] = BRIDGE
    return table.concat(out, "\n")
end)

return plugin

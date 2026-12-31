--[[
    InPost Plugin dla vCLU (API 2)

    Fabryka obiektow sledzacych paczki InPost przez publiczne API sledzenia
    (ShipX, bez logowania i bez klucza). Numery paczek moga przychodzic z Gmaila.
    Plugin tylko pilnuje paczek i wywoluje zdarzenia; sygnaly dla Grentona
    (wyjscia DOUT) wysyla modul, ktory pisze kreator (Plugins -> Konfiguruj).

    Recznie:
        local inpost = Plugin.getPlugin("@vonxavier/inpost")
        local paczki = inpost:create({ id = "paczki" })   -- Gmail z ustawien kreatora

        paczki:on("ready", function(p) print("Paczka czeka: " .. p.number) end)
        paczki:track("520000000000000000000001")           -- recznie dodany numer
]]

--------------------------------------------------------------------------------
-- PLUGIN REGISTRATION
--------------------------------------------------------------------------------

local plugin = Plugin:new("inpost", {
    name = "InPost Paczki",
    version = "0.6.0",
    description = "Factory for InPost parcel tracking"
})
-- vclu 1.12 does not read "requires" in plugin.json: say what is missing instead of failing later
if type(plugin.has) ~= "function" then
    error("@vonxavier/inpost needs vclu 1.13 or newer", 0)
end

-- Ustawienia z kreatora (sekrety: tylko przez plugin:secret, w zmiennej lokalnej).
local settings = {
    interval = 600,
    gmail = false,
    clientId = "",
    query = "from:inpost.pl newer_than:3d",
    mailInterval = 300
}

local API = "https://api-shipx-pl.easypack24.net/v1/tracking/"

local EVENTS = { new = true, status = true, ready = true, delivered = true, pickup = true }

-- Statusy końcowe: po nich paczka przestaje być śledzona.
local FINAL = { delivered = true, returned_to_sender = true, canceled = true }

local LABELS = {
    created = "Etykieta utworzona",
    offers_prepared = "Oferta przygotowana",
    confirmed = "Paczka potwierdzona",
    dispatched_by_sender = "Nadawca wysłał paczkę",
    collected_from_sender = "Odebrana od nadawcy",
    taken_by_courier = "Odebrana przez kuriera",
    adopted_at_source_branch = "Przyjęta w oddziale",
    sent_from_source_branch = "Wysłana z oddziału",
    adopted_at_sorting_center = "W sortowni",
    sent_from_sorting_center = "Wyjechała z sortowni",
    out_for_delivery = "W doręczeniu",
    ready_to_pickup = "Gotowa do odbioru",
    pickup_reminder_sent = "Przypomnienie o odbiorze",
    delivered = "Doręczona",
    avizo = "Awizo",
    returned_to_sender = "Zwrot do nadawcy",
    canceled = "Anulowana"
}

--------------------------------------------------------------------------------
-- GMAIL HELPERS
--------------------------------------------------------------------------------

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_INDEX = {}
for i = 1, #B64 do B64_INDEX[B64:sub(i, i)] = i - 1 end

-- table.concat over tens of thousands of pieces overflows the Lua stack in the
-- vCLU runtime ("registry overflow"), so long lists are joined in blocks.
local function concatLarge(list)
    while #list > 200 do
        local merged = {}
        for i = 1, #list, 200 do
            merged[#merged + 1] = table.concat(list, "", i, math.min(i + 199, #list))
        end
        list = merged
    end
    return table.concat(list)
end

-- Gmail gives bodies as base64url. Plain arithmetic, no bit operators, so it
-- runs on any Lua the runtime embeds.
local function b64urlDecode(data)
    data = tostring(data or "")
    data = data:gsub("%-", "+")
    data = data:gsub("_", "/")
    data = data:gsub("[^%w%+/]", "")
    local out, i = {}, 1
    while i <= #data do
        local chunk = data:sub(i, i + 3)
        local n, count = 0, #chunk
        for j = 1, 4 do
            n = n * 64 + (B64_INDEX[chunk:sub(j, j)] or 0)
        end
        local b1 = math.floor(n / 65536)
        local b2 = math.floor(n / 256) % 256
        local b3 = n % 256
        if count >= 2 then out[#out + 1] = string.char(b1) end
        if count >= 3 then out[#out + 1] = string.char(b2) end
        if count >= 4 then out[#out + 1] = string.char(b3) end
        i = i + 4
    end
    return concatLarge(out)
end

-- All text of a Gmail message: the snippet plus every text part of the body.
local function messageText(msg)
    local parts = { tostring(msg.snippet or "") }
    local function walk(node)
        if type(node) ~= "table" then return end
        local body = node.body
        if type(body) == "table" and type(body.data) == "string" and #body.data <= 400000 then
            parts[#parts + 1] = b64urlDecode(body.data)
        end
        if type(node.parts) == "table" then
            for _, child in ipairs(node.parts) do walk(child) end
        end
    end
    walk(msg.payload)
    return table.concat(parts, "\n")
end

-- InPost tracking numbers are 24 digits.
local function findNumbers(text)
    local found, seen = {}, {}
    for run in tostring(text):gmatch("%d+") do
        if #run == 24 and not seen[run] then
            seen[run] = true
            found[#found + 1] = run
        end
    end
    return found
end

-- HTML -> plain text, enough to find labels and the values next to them.
local function htmlToText(html)
    local t = tostring(html)
    t = t:gsub("<[sS][tT][yY][lL][eE].-</[sS][tT][yY][lL][eE]>", " ")
    t = t:gsub("<[sS][cC][rR][iI][pP][tT].-</[sS][cC][rR][iI][pP][tT]>", " ")
    t = t:gsub("<[^>]*>", " ")
    t = t:gsub("&nbsp;", " "):gsub("&#160;", " "):gsub("&amp;", "&")
    t = t:gsub("&#43;", "+"):gsub("&plus;", "+")
    t = t:gsub("%s+", " ")
    return t
end

-- Pickup details from the "parcel is waiting" mail: the pickup code, the phone
-- number it is tied to and the deadline. Returns nil when the mail has none.
-- The values are never logged: they open the locker.
local function findPickup(text)
    local plain = htmlToText(text)
    local lower = plain:lower()
    local out = {}

    local at = lower:find("kod odbioru", 1, true)
    if at then
        for run in plain:sub(at + 11, at + 100):gmatch("%d+") do
            if #run == 6 then out.code = run break end
        end
    end
    if not out.code then return nil end

    at = lower:find("numer telefonu", 1, true)
    if at then
        for run in plain:sub(at + 14, at + 100):gmatch("%+?%d[%d ]*") do
            local digits = run:gsub("[^%d]", "")
            if #digits >= 9 and #digits <= 12 then
                out.phone = (run:sub(1, 1) == "+" and "+" or "") .. digits
                break
            end
        end
    end

    at = lower:find("do kiedy masz czas", 1, true)
    if at then
        local day, hour = plain:sub(at, at + 160):match("(%d+%.%d+)%s*[Gg]odz%.?%s*(%d+:%d+)")
        if day then out.until_ = day .. " " .. hour end
    end
    return out
end

--------------------------------------------------------------------------------
-- PARCELS OBJECT
--------------------------------------------------------------------------------

-- Method table copied onto each instance. The plugin sandbox exposes no
-- setmetatable, so inheritance through __index is not available here.
local Parcels = {}

local function cleanNumber(n)
    if n == nil then return nil end
    n = tostring(n):gsub("%s", "")
    if n == "" then return nil end
    return n
end

function Parcels:new(options, mail)
    local obj = {
        _id = options.id or "inpost",
        _interval = options.interval or settings.interval,
        _parcels = {},     -- numer -> { status, machine }
        _order = {},       -- numery w kolejności dodania
        _handlers = { new = {}, status = {}, ready = {}, delivered = {}, pickup = {} },
        _lastError = nil,
        _poller = nil,
        _mail = mail,
        _mailPoller = nil,
        _mailSeen = {},    -- id maila -> true
        _mailSeenOrder = {},
        _tokenValue = nil,
        _tokenExp = 0,
        _lastMailError = nil,
        _sensorReady = nil,
        _sensorActive = nil
    }
    for name, fn in pairs(Parcels) do obj[name] = fn end

    obj:_restore()
    obj:_restoreSeen()
    for _, n in ipairs(options.numbers or {}) do obj:track(n) end

    obj._sensorReady = plugin:sensor(obj._id .. "_ready", function() return obj:readyCount() end)
    obj._sensorActive = plugin:sensor(obj._id .. "_active", function() return obj:count() end)

    if options.polling ~= false then
        obj:_start()
        if obj._mail then obj:_startMail() end
    end

    -- Numer można też podać z zewnątrz przez MQTT (wbudowany broker vCLU).
    -- Wymaga zgody "mqtt" w oknie pluginu; bez niej plugin dziala dalej.
    local okMqtt, errMqtt = pcall(function()
        plugin:mqttSubscribe("vclu/inpost/" .. obj._id .. "/add", function(topic, payload)
            obj:track(payload)
        end)
    end)
    if not okMqtt then
        plugin:log("warn", "InPost: MQTT add topic unavailable: " .. tostring(errMqtt))
    end
    return obj
end

--------------------------------------------------------------------------------
-- STORE
--------------------------------------------------------------------------------

-- Numery i ostatnie statusy leżą w KV wtyczki, żeby po restarcie nie ogłaszać
-- drugi raz tego, co już było.
function Parcels:_save()
    local data = {}
    for _, n in ipairs(self._order) do
        local p = self._parcels[n]
        data[#data + 1] = { number = n, status = p.status, machine = p.machine, pickup = p.pickup }
    end
    plugin:kvSet("parcels:" .. self._id, data)
end

function Parcels:_restore()
    local data = plugin:kvGet("parcels:" .. self._id, {})
    for _, row in ipairs(data) do
        if row.number and not self._parcels[row.number] then
            self._parcels[row.number] = { status = row.status, machine = row.machine, pickup = row.pickup }
            self._order[#self._order + 1] = row.number
        end
    end
end

--------------------------------------------------------------------------------
-- EVENTS
--------------------------------------------------------------------------------

function Parcels:_fire(event, ...)
    for _, fn in ipairs(self._handlers[event]) do
        local ok, err = pcall(fn, ...)
        if not ok then
            plugin:log("error", "InPost handler '" .. event .. "': " .. tostring(err))
        end
    end
end

local function snapshot(number, p)
    return {
        number = number,
        status = p.status,
        label = LABELS[p.status] or p.status,
        machine = p.machine,
        pickup = p.pickup   -- { code, phone, until_ } or nil
    }
end

--- Calls fn on an event; returns a function that removes it.
-- new(parcel): a tracked parcel got its first status; status(parcel, previous):
-- the status changed; ready(parcel): waiting for pickup; delivered(parcel).
-- parcel = { number, status, label, machine }
function Parcels:on(event, fn)
    if not EVENTS[event] then error("inpost: unknown event '" .. tostring(event) .. "'") end
    if type(fn) ~= "function" then error("inpost: on() needs a function") end
    local list = self._handlers[event]
    list[#list + 1] = fn
    return function()
        for i, f in ipairs(list) do
            if f == fn then
                table.remove(list, i)
                return
            end
        end
    end
end

--------------------------------------------------------------------------------
-- TRACKING
--------------------------------------------------------------------------------

--- Start tracking a parcel by its tracking number. Returns false for an empty
-- number or one that is already tracked.
function Parcels:track(number)
    number = cleanNumber(number)
    if not number or self._parcels[number] then return false end
    self._parcels[number] = {}
    self._order[#self._order + 1] = number
    self:_save()
    plugin:log("info", "InPost " .. self._id .. ": tracking " .. number)
    if self._poller then self:_check(number) end
    return true
end

--- Stop tracking a parcel.
function Parcels:untrack(number)
    number = cleanNumber(number)
    if not number or not self._parcels[number] then return false end
    self._parcels[number] = nil
    for i, n in ipairs(self._order) do
        if n == number then
            table.remove(self._order, i)
            break
        end
    end
    self:_save()
    return true
end

-- Applies a fresh status from the API and fires the events it earns.
function Parcels:_apply(number, status, machine)
    local p = self._parcels[number]
    if not p or not status then return end
    local previous = p.status
    p.machine = machine or p.machine
    if previous == status then return end
    p.status = status
    self:_save()

    local parcel = snapshot(number, p)
    if previous == nil then
        self:_fire("new", parcel)
    else
        self:_fire("status", parcel, previous)
    end
    if status == "ready_to_pickup" then self:_fire("ready", parcel) end
    if status == "delivered" then self:_fire("delivered", parcel) end

    for _, sensor in ipairs({ self._sensorReady, self._sensorActive }) do
        if sensor and sensor._notify then sensor:_notify() end
    end

    -- Paczka w statusie końcowym zostaje na liście do następnego odświeżenia,
    -- potem znika, żeby lista nie rosła.
    if FINAL[status] then
        self._finished = self._finished or {}
        self._finished[number] = true
        p.pickup = nil
        self:_save()
    end
end

-- Stores the pickup details found in a mail. If the parcel is already waiting,
-- "pickup" fires so a notification can carry the code.
function Parcels:_setPickup(number, pickup)
    local p = self._parcels[number]
    if not p or not pickup or FINAL[p.status or ""] then return end
    if p.pickup and p.pickup.code == pickup.code then return end
    p.pickup = pickup
    self:_save()
    if p.status == "ready_to_pickup" then self:_fire("pickup", snapshot(number, p)) end
end

-- A red notification is for something to act on. A connection that failed once is not: the poller
-- tries again by itself. So a lost connection is a warning, and an error only after an hour of it;
-- a refused login or missing data is an error at once. Either is repeated once a day, not every check.
local TROUBLE_AFTER = 3600
local TROUBLE_REPEAT = 86400
local NEEDS_YOU = { "invalid_", "oauth client", "unauthorized", "access_denied", "brak danych", "HTTP 400", "HTTP 401", "HTTP 403",
    "expired or revoked" }

local function needsYou(err)
    local e = tostring(err):lower()
    for _, s in ipairs(NEEDS_YOU) do
        if e:find(s:lower(), 1, true) then return true end
    end
    return false
end

-- what: "mail" or "status" (InPost's tracking)
function Parcels:_trouble(what, err)
    self._troubles = self._troubles or {}
    local now, t = os.time(), self._troubles[what]
    if not t then
        t = { since = now }
        self._troubles[what] = t
    end
    local text = "InPost " .. self._id .. ": " .. tostring(err)
    local bad = needsYou(err)
    if bad or now - t.since >= TROUBLE_AFTER then
        if not t.told or now - t.told >= TROUBLE_REPEAT or (bad and not t.bad) then
            t.told = now
            t.bad = bad
            if not bad then
                text = text .. " (brak połączenia od " .. math.floor((now - t.since) / 60) .. " min)"
            end
            plugin:log("error", text)
        end
    elseif not t.warned then
        t.warned = true
        plugin:log("warn", text .. " (spróbuję ponownie)")
    end
end

function Parcels:_troubleOver(what)
    if not self._troubles or not self._troubles[what] then return end
    self._troubles[what] = nil
    plugin:log("info", "InPost " .. self._id .. ": " .. (what == "mail" and "Gmail" or "InPost") .. " znów odpowiada")
end

function Parcels:_check(number, done)
    plugin:httpRequest({
        url = API .. number,
        timeout = 10000,
        parseJson = "success"
    }, function(resp)
        if resp.err then
            local p = self._parcels[number]
            if p and tostring(resp.err):find("404", 1, true) then
                -- InPost nie zna (juz) tego numeru: pomylka, stary numer testowy
                -- albo paczka wygasla. Po 3 kolejnych odpowiedziach 404 przestajemy
                -- ja sledzic, zamiast zglaszac blad przy kazdym sprawdzeniu.
                p.misses = (p.misses or 0) + 1
                if p.misses >= 3 then
                    plugin:log("info", "InPost " .. number .. ": numer nieznany InPost (404), przestaje go sledzic")
                    self:untrack(number)
                else
                    plugin:log("info", "InPost " .. number .. ": InPost jeszcze nie zna tego numeru (404), proba " .. p.misses .. "/3")
                end
                if done then done(true) end
                return
            end
            self._lastError = number .. ": " .. tostring(resp.err)
            plugin:log("warn", "InPost " .. number .. ": " .. tostring(resp.err))
            if done then done(false) end
            return
        end
        do
            local p = self._parcels[number]
            if p then p.misses = nil end
        end
        local json = resp.json
        if type(json) ~= "table" or not json.status then
            self._lastError = number .. ": no status in response"
            if done then done(false) end
            return
        end
        local attrs = type(json.custom_attributes) == "table" and json.custom_attributes or {}
        self._lastError = nil
        self:_apply(number, json.status, attrs.target_machine_id)
        if done then done(true) end
    end)
end

function Parcels:_checkAll(done)
    -- Statusy końcowe z poprzedniego obiegu usuwamy teraz.
    if self._finished then
        for number in pairs(self._finished) do self:untrack(number) end
        self._finished = nil
    end

    local numbers = {}
    for i, n in ipairs(self._order) do numbers[i] = n end
    local pending, okCount = #numbers, 0
    if pending == 0 then
        if done then done() end
        return
    end
    for _, n in ipairs(numbers) do
        self:_check(n, function(ok)
            if ok then okCount = okCount + 1 end
            pending = pending - 1
            if pending == 0 and okCount > 0 then self:_troubleOver("status") end
            if pending == 0 and done then
                if okCount == 0 then done(nil, self._lastError or "all requests failed") else done() end
            end
        end)
    end
end

function Parcels:_start()
    self._poller = plugin:poller("inpost_" .. self._id, {
        interval = self._interval * 1000,
        immediate = true,
        timeout = 30000,
        retry = { maxAttempts = 2, backoff = 5000 },
        onTick = function(done) self:_checkAll(done) end,
        onError = function(err)
            self._lastError = tostring(err)
            self:_trouble("status", err)
        end
    })
    self._poller:start()
end

function Parcels:_stop()
    if self._poller then self._poller:stop() end
    if self._mailPoller then self._mailPoller:stop() end
end

--------------------------------------------------------------------------------
-- GMAIL
--------------------------------------------------------------------------------

function Parcels:_restoreSeen()
    local ids = plugin:kvGet("mailseen:" .. self._id, {})
    for _, id in ipairs(ids) do
        self._mailSeen[id] = true
        self._mailSeenOrder[#self._mailSeenOrder + 1] = id
    end
end

function Parcels:_markSeen(id)
    if self._mailSeen[id] then return end
    self._mailSeen[id] = true
    self._mailSeenOrder[#self._mailSeenOrder + 1] = id
    while #self._mailSeenOrder > 300 do
        local old = table.remove(self._mailSeenOrder, 1)
        self._mailSeen[old] = nil
    end
    plugin:kvSet("mailseen:" .. self._id, self._mailSeenOrder)
end

-- Access token from the refresh token; kept until a minute before it expires.
function Parcels:_mailToken(cb)
    if self._tokenValue and os.time() < self._tokenExp - 60 then
        cb(self._tokenValue)
        return
    end
    local m = self._mail
    -- Sekrety kreatora trafiaja tylko do zmiennych lokalnych (nie do pol obiektu).
    local clientId, clientSecret, refreshToken
    if m._wizard then
        clientId = settings.clientId
        clientSecret = plugin:secret("clientSecret")
        refreshToken = plugin:secret("refreshToken")
    else
        clientId, clientSecret, refreshToken = m.clientId, m.clientSecret, m.refreshToken
    end
    if not clientId or clientId == "" or not clientSecret or clientSecret == ""
        or not refreshToken or refreshToken == "" then
        cb(nil, "gmail: brak danych Google (uzupelnij je w kreatorze pluginu)")
        return
    end
    plugin:httpRequest({
        url = "https://oauth2.googleapis.com/token",
        method = "POST",
        form = {
            client_id = clientId,
            client_secret = clientSecret,
            refresh_token = refreshToken,
            grant_type = "refresh_token"
        },
        timeout = 10000,
        parseJson = "always"
    }, function(resp)
        local j = resp.json
        if resp.err or type(j) ~= "table" or not j.access_token then
            local why = (type(j) == "table" and (j.error_description or j.error)) or resp.err or "no token"
            cb(nil, "gmail token: " .. tostring(why))
            return
        end
        self._tokenValue = j.access_token
        self._tokenExp = os.time() + (tonumber(j.expires_in) or 3600)
        cb(self._tokenValue)
    end)
end

function Parcels:_gmailGet(path, query, cb)
    self:_mailToken(function(token, err)
        if not token then cb(nil, err) return end
        plugin:httpRequest({
            url = plugin:url("https://gmail.googleapis.com/gmail/v1/users/me/" .. path, query),
            headers = { ["Authorization"] = plugin:bearerAuth(token) },
            timeout = 15000,
            parseJson = "success"
        }, function(resp)
            if resp.err then
                if resp.status == 401 then self._tokenValue = nil end
                cb(nil, "gmail " .. path .. ": " .. tostring(resp.err))
                return
            end
            cb(resp.json or {})
        end)
    end)
end

-- Looks for new InPost mails and starts tracking the numbers in them.
function Parcels:_mailCheck(done)
    local m = self._mail
    local query = m.query or "from:inpost.pl newer_than:3d"
    self:_gmailGet("messages", { q = query, maxResults = 20 }, function(list, err)
        if not list then
            self._lastMailError = err
            self:_trouble("mail", err)
            if done then done(nil, err) end
            return
        end
        self:_troubleOver("mail")
        local ids = {}
        for _, row in ipairs(list.messages or {}) do
            if row.id and not self._mailSeen[row.id] then ids[#ids + 1] = row.id end
        end
        local pending = #ids
        if pending == 0 then
            self._lastMailError = nil
            if done then done() end
            return
        end
        for _, id in ipairs(ids) do
            self:_gmailGet("messages/" .. id, { format = "full" }, function(msg, merr)
                if msg then
                    -- One odd mail must not stall the whole check.
                    local ok, perr = pcall(function()
                        local text = messageText(msg)
                        local numbers = findNumbers(text)
                        for _, number in ipairs(numbers) do
                            self:track(number)
                        end
                        local pickup = #numbers > 0 and findPickup(text) or nil
                        if pickup then
                            for _, number in ipairs(numbers) do self:_setPickup(number, pickup) end
                        end
                    end)
                    if not ok then
                        self._lastMailError = "mail " .. id .. ": " .. tostring(perr)
                        plugin:log("warn", "InPost: cannot read mail " .. id .. ": " .. tostring(perr))
                    end
                    self:_markSeen(id)
                else
                    self._lastMailError = merr
                    plugin:log("warn", "InPost: " .. tostring(merr))
                end
                pending = pending - 1
                if pending == 0 and done then done() end
            end)
        end
    end)
end

function Parcels:_startMail()
    local m = self._mail
    self._mailPoller = plugin:poller("inpost_mail_" .. self._id, {
        interval = (m.interval or 300) * 1000,
        immediate = true,
        timeout = 60000,
        retry = { maxAttempts = 2, backoff = 10000 },
        onTick = function(done) self:_mailCheck(done) end,
        onError = function(err)
            self._lastMailError = tostring(err)
            self:_trouble("mail", err)
        end
    })
    self._mailPoller:start()
end

--------------------------------------------------------------------------------
-- PUBLIC API
--------------------------------------------------------------------------------

--- Number of tracked parcels.
function Parcels:count() return #self._order end

--- Number of parcels waiting for pickup.
function Parcels:readyCount()
    local n = 0
    for _, number in ipairs(self._order) do
        if self._parcels[number].status == "ready_to_pickup" then n = n + 1 end
    end
    return n
end

--- Tracked parcels in the order they were added.
function Parcels:list()
    local out = {}
    for _, number in ipairs(self._order) do
        out[#out + 1] = snapshot(number, self._parcels[number])
    end
    return out
end

--- Sensor with the number of parcels waiting for pickup, for expose().
function Parcels:sensor() return self._sensorReady end

--- Ask InPost again right away.
function Parcels:refresh()
    if self._poller then self._poller:poll() end
end

--- Check Gmail for new InPost mails right away.
function Parcels:refreshMail()
    if self._mailPoller then self._mailPoller:poll() end
end

function Parcels:getId() return self._id end

function Parcels:getState()
    return {
        id = self._id,
        tracked = self:count(),
        ready = self:readyCount(),
        parcels = self:list(),
        lastError = self._lastError,
        mailError = self._lastMailError
    }
end

--------------------------------------------------------------------------------
-- PLUGIN FACTORY
--------------------------------------------------------------------------------

local instances = {}

plugin:onInit(function(cfg)
    cfg = cfg or {}
    settings.interval = plugin:coerceNumber(cfg.interval, 600)
    settings.gmail = cfg.gmail == true
    settings.clientId = plugin:coerceString(cfg.clientId, "")
    settings.query = plugin:coerceString(cfg.query, "from:inpost.pl newer_than:3d")
    settings.mailInterval = plugin:coerceNumber(cfg.mailInterval, 300)
    plugin:log("info", "InPost factory ready")
end)

plugin:onCleanup(function()
    for _, p in ipairs(instances) do p:_stop() end
    instances = {}
    plugin:log("info", "InPost cleanup")
end)

--- Create a parcel tracker
-- @param options table { id, numbers, interval, polling, gmail }
-- gmail: omitted = settings from the wizard, false = no mail, table = by hand
-- @return Parcels
function plugin:create(options)
    options = options or {}
    if options.id ~= nil and (type(options.id) ~= "string" or options.id == "") then
        error("inpost:create: id must be a non-empty string")
    end
    if options.interval ~= nil and (type(options.interval) ~= "number" or options.interval < 60) then
        error("inpost:create: interval must be a number of seconds, 60 or more")
    end
    if options.numbers ~= nil and type(options.numbers) ~= "table" then
        error("inpost:create: numbers must be a list")
    end
    -- gmail: brak = z ustawien kreatora (jesli wlaczone), false = bez poczty,
    -- tabela = dane podane recznie w kodzie (jak w wersji 0.1.x)
    local mail
    local g = options.gmail
    if g == nil or g == true then
        if settings.gmail then
            mail = { _wizard = true, query = settings.query, interval = settings.mailInterval }
        end
    elseif g == false then
        mail = nil
    elseif type(g) == "table" then
        for _, k in ipairs({ "clientId", "clientSecret", "refreshToken" }) do
            if type(g[k]) ~= "string" or g[k] == "" then
                error("inpost:create: gmail." .. k .. " is required")
            end
        end
        if g.interval ~= nil and (type(g.interval) ~= "number" or g.interval < 60) then
            error("inpost:create: gmail.interval must be a number of seconds, 60 or more")
        end
        mail = g
    else
        error("inpost:create: gmail must be a table, true or false")
    end
    local id = options.id or "inpost"
    for _, p in ipairs(instances) do
        if p._id == id then
            plugin:log("error", "InPost: duplicate id '" .. id .. "', returning the existing one")
            return p
        end
    end

    local p = Parcels:new(options, mail)
    instances[#instances + 1] = p
    plugin:log("info", "Created: " .. id)
    return p
end

function plugin:getInstances()
    return instances
end

--------------------------------------------------------------------------------
-- WIZARD: module code
--------------------------------------------------------------------------------

local BRIDGE = [==[
local IMPULS_MS = 1000  -- dlugosc impulsu (1 s)

local function log(level, text)
    Logger:getShared()[level](Logger:getShared(), "[InPost] " .. text)
end

-- Zapis z Object Managera "CLU->DOU" zamieniamy na "CLU.DOU".
local function obiekt(nazwa)
    local sciezka = SCIEZKI[nazwa]
    if sciezka == nil or sciezka == "" then return nil end
    sciezka = sciezka:gsub("%s", ""):gsub("%-%>", ".")
    local ok, o = pcall(function() return _:get(sciezka) end)
    if not ok or o == nil then
        log("warn", "nie znaleziono obiektu " .. sciezka .. " (" .. nazwa .. "), sprawdz w Debug -> Registry")
        return nil
    end
    return o
end

local nowa, gotowa, doreczona = obiekt("nowa"), obiekt("gotowa"), obiekt("doreczona")
local poziomy = { obiekt("czeka1"), obiekt("czeka2"), obiekt("czeka3"), obiekt("czeka4") }

local function impuls(o)
    if o then o:switchOn(IMPULS_MS) end
end

-- Poziomy: wyjscie ON, gdy czeka co najmniej 1, 2, 3, 4 paczki.
local function odswiez()
    local n = paczki:readyCount()
    for i = 1, 4 do
        if poziomy[i] then poziomy[i]:setValue(n >= i and 1 or 0) end
    end
end

-- Powiadomienia w aplikacji vCLU (przez chmure vCLU).
-- Od vCLU 1.17 powiadomienie ma nadawcę "inpost" (strona Powiadomienia: kanały i wyciszenie),
-- gdy idzie do wszystkich; do wybranych osób i na starszym vCLU idzie jak dotąd przez Cloud.notify
local function wyslijPowiadomienie(n)
    if Notify and Notify.new and (n.to == nil or n.to == "all") then
        local p = Notify.new(n.title):from("inpost"):body(n.body):priority(n.priority or "normal")
        if n.tag then p:tag(n.tag) end
        return p:send()
    end
    if not (Cloud and Cloud.notify) then return nil, "brak Cloud.notify" end
    return Cloud.notify(n)
end
local brakChmuryZgloszony = false
local function powiadom(tytul, tresc, numer, wazne)
    if not POWIADOMIENIA.wlaczone then return end
    local ok, id, powod = pcall(function()
        return wyslijPowiadomienie({
            title = tytul,
            body = tresc,
            to = POWIADOMIENIA.komu,
            tag = "inpost-" .. numer,
            priority = wazne and "high" or "normal"
        })
    end)
    if ok and id then return end
    if not brakChmuryZgloszony then
        brakChmuryZgloszony = true
        log("warn", "powiadomienie nie poszlo: " .. tostring(ok and powod or id) ..
            " (sprawdz, czy vCLU jest polaczone z chmura vCLU)")
    end
end

-- Opis paczki. Kod odbioru i telefon tylko, gdy wlaczono to w kreatorze.
local function opis(p, zKodem)
    local t = p.label
    if p.machine and p.machine ~= "" then t = t .. " - paczkomat " .. p.machine end
    local k = p.pickup
    if zKodem and POWIADOMIENIA.kod and k then
        t = t .. ". Kod odbioru: " .. k.code
        if k.phone then t = t .. ", telefon " .. k.phone end
        if k.until_ then t = t .. ". Do " .. k.until_ end
    end
    return t
end

paczki:on("new", function(p)
    log("info", "nowa paczka " .. p.number .. ": " .. p.label)
    impuls(nowa)
    if POWIADOMIENIA.nowa then powiadom("Nowa paczka InPost", opis(p), p.number, false) end
end)
paczki:on("ready", function(p)
    log("info", "paczka " .. p.number .. " czeka na odbior")
    impuls(gotowa)
    odswiez()
    powiadom("Paczka czeka w paczkomacie", opis(p, true), p.number, true)
end)
-- Mail z kodem przyszedl juz po statusie "czeka": powiadomienie z kodem zastapi poprzednie.
paczki:on("pickup", function(p)
    if POWIADOMIENIA.kod then powiadom("Paczka czeka w paczkomacie", opis(p, true), p.number, true) end
end)
paczki:on("delivered", function(p)
    log("info", "paczka " .. p.number .. " odebrana")
    impuls(doreczona)
    odswiez()
    powiadom("Paczka odebrana", "Numer " .. p.number, p.number, false)
end)
paczki:on("status", function() odswiez() end)

-- Liczba czekajacych paczek -> cecha uzytkownika na CLU. CLU:bind pisze bez czekania na
-- odpowiedz (setVar), powtarza zapis po restarcie CLU i opcjonalnie odpala skrypt z OM.
if CECHA.clu ~= "" then
    local okc, clu = pcall(function() return _:get(CECHA.clu) end)
    if not okc or clu == nil then clu = rawget(_G, CECHA.clu) end
    if clu == nil then
        log("warn", "nie znaleziono CLU " .. CECHA.clu .. " (cecha " .. CECHA.nazwa .. "), sprawdz w Debug -> Registry")
    elseif type(clu.bind) ~= "function" then
        log("warn", CECHA.clu .. " nie ma bind: zaktualizuj vCLU (cecha CLU wymaga wersji 1.13 lub nowszej)")
    else
        local opcje = { type = "number" }
        if CECHA.skrypt ~= "" then opcje.script = CECHA.skrypt end
        local okb, err = pcall(function() clu:bind(CECHA.nazwa, paczki:sensor(), opcje) end)
        if okb then
            log("info", "liczba paczek -> " .. CECHA.clu .. "." .. CECHA.nazwa)
        else
            log("warn", "cecha " .. CECHA.clu .. "." .. CECHA.nazwa .. ": " .. tostring(err))
        end
    end
end

odswiez()  -- stan po restarcie
log("info", "uruchomiono")
]==]

local function q(s) return string.format("%q", tostring(s or "")) end

plugin:moduleCode(function(cfg, rows)
    cfg = cfg or {}
    -- Cecha na CLU: "CLU221000290.paczki_czeka"; skrypt OM (opcjonalnie) po kazdej zmianie.
    local clu, feat, script = "", "", ""
    local rawFeature = tostring(cfg.cluFeature or ""):gsub("%s", ""):gsub("%-%>", ".")
    if rawFeature ~= "" then
        local c, f = rawFeature:match("^([%w_]+)%.([%a_][%w_]*)$")
        if c then
            clu, feat = c, f
            local sc = tostring(cfg.cluScript or ""):gsub("%s", "")
            if sc:match("^[%a_][%w_]*$") then script = sc end
        else
            plugin:log("warn", "cecha CLU w formie CLU.nazwa, np. CLU221000290.paczki_czeka (dostalem: " .. rawFeature .. ")")
        end
    end
    local out = {
        "local inpost = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not inpost then",
        '    Logger:getShared():warn("[InPost] plugin nie jest wczytany (Plugins -> Installed, ma byc enabled)")',
        "    return",
        "end",
        "",
        'local paczki = inpost:create({ id = "paczki" })',
        "",
        "-- Wyjscia Grentona (DOUT). Pusty tekst = wyjscie nieuzywane.",
        "local SCIEZKI = {",
        "    nowa      = " .. q(cfg.outNew) .. ",  -- impuls: nowa paczka",
        "    gotowa    = " .. q(cfg.outReady) .. ",  -- impuls: paczka czeka w paczkomacie",
        "    doreczona = " .. q(cfg.outDelivered) .. ",  -- impuls: paczka odebrana",
        "    czeka1    = " .. q(cfg.outWaiting1) .. ",  -- stan ON: czeka co najmniej 1 paczka",
        "    czeka2    = " .. q(cfg.outWaiting2) .. ",  -- stan ON: czekaja co najmniej 2",
        "    czeka3    = " .. q(cfg.outWaiting3) .. ",  -- stan ON: czekaja co najmniej 3",
        "    czeka4    = " .. q(cfg.outWaiting4) .. ",  -- stan ON: czekaja co najmniej 4",
        "}",
        "",
        "-- Liczba czekajacych paczek jako cecha uzytkownika na CLU (zapis bez czekania na odpowiedz).",
        "local CECHA = { clu = " .. q(clu) .. ", nazwa = " .. q(feat) .. ", skrypt = " .. q(script) .. " }",
        "",
        "-- Powiadomienia w aplikacji vCLU.",
        "local POWIADOMIENIA = {",
        "    wlaczone = " .. tostring(cfg.notifyApp ~= false) .. ",",
        "    nowa     = " .. tostring(cfg.notifyNew ~= false) .. ",",
        "    komu     = " .. q(cfg.notifyTo == "admins" and "admins" or "all") .. ",",
        "    kod      = " .. tostring(cfg.notifyCode == true) .. ",  -- kod odbioru i telefon w tresci",
        "}",
        "",
        BRIDGE
    }
    return table.concat(out, "\n")
end)

return plugin

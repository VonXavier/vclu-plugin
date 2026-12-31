--- Tests for the inpost plugin.
--
-- Run from the repository root:
--   lua plugins/inpost/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

local answers = {}
local requests = {}

local mails = {}      -- id -> message table
local mailCalls = { token = 0, list = 0, get = 0 }
local tokenOk = true
local lastForm = nil

local env = harness.install({
    http = function(req)
        local url = tostring(req.url)
        if url:find("oauth2.googleapis.com/token", 1, true) then
            mailCalls.token = mailCalls.token + 1
            lastForm = req.form
            if not tokenOk then return { status = 400, json = { error = "invalid_grant" } } end
            return { status = 200, json = { access_token = "tok", expires_in = 3600 } }
        end
        if url:find("gmail.googleapis.com", 1, true) then
            local id = url:match("/messages/([%w]+)")
            if id then
                mailCalls.get = mailCalls.get + 1
                return { status = 200, json = mails[id] }
            end
            mailCalls.list = mailCalls.list + 1
            local rows = {}
            for mid in pairs(mails) do rows[#rows + 1] = { id = mid } end
            table.sort(rows, function(a, b) return a.id < b.id end)
            return { status = 200, json = { messages = rows } }
        end
        local number = tostring(req.url):match("tracking/(%w+)$")
        requests[#requests + 1] = number
        local a = answers[number]
        if a == nil then return { status = 404 } end
        if a == "down" then return { err = "timeout" } end
        return { status = 200, json = { tracking_number = number, status = a, custom_attributes = { target_machine_id = "WAW01M" } } }
    end
})

local subs = {}
function Plugin:mqttSubscribe(topic, fn) subs[topic] = fn end

local plugin = dofile(here .. "/init.lua")

--------------------------------------------------------------------------------
-- FACTORY
--------------------------------------------------------------------------------

answers["111"] = "confirmed"
local p = plugin:create({ id = "paczki", numbers = { "111", " 111 ", "" } })
check("create returns an instance with its id", p:getId() == "paczki")
check("duplicate numbers and empty ones are ignored", p:count() == 1)
check("duplicate id returns the same instance", plugin:create({ id = "paczki" }) == p)
check("a bad interval is an error", not pcall(function() plugin:create({ id = "x", interval = 5 }) end))
check("polling is on by default", env.pollers["inpost_paczki"] ~= nil and env.pollers["inpost_paczki"].started)
check("the ready sensor is registered", env.sensors["paczki_ready"] ~= nil)
check("the active sensor is registered", env.sensors["paczki_active"] ~= nil)
check("no clobbered sensors", #env.clobbered == 0)

for _, name in ipairs({ "track", "untrack", "on", "count", "readyCount", "list", "sensor", "refresh", "getState", "getId" }) do
    check("method " .. name .. " is on the instance", type(rawget(p, name)) == "function")
end
local src = io.open(here .. "/init.lua"):read("a")
check("plugin does not call setmetatable", src:find("setmetatable%s*%(") == nil)

--------------------------------------------------------------------------------
-- EVENTS
--------------------------------------------------------------------------------

local got = { new = {}, status = {}, ready = {}, delivered = {} }
for ev in pairs(got) do
    p:on(ev, function(parcel, prev) got[ev][#got[ev] + 1] = { parcel = parcel, prev = prev } end)
end
check("unknown event is an error", not pcall(function() p:on("nope", function() end) end))
check("on() without a function is an error", not pcall(function() p:on("new") end))

env.tick("inpost_paczki")
check("first status fires new", #got.new == 1 and got.new[1].parcel.number == "111")
check("new carries a Polish label", got.new[1].parcel.label == "Paczka potwierdzona")
check("new carries the machine", got.new[1].parcel.machine == "WAW01M")
check("no status event on the first status", #got.status == 0)

env.tick("inpost_paczki")
check("same status fires nothing", #got.new == 1 and #got.status == 0)

answers["111"] = "ready_to_pickup"
env.tick("inpost_paczki")
check("a change fires status with the previous one", #got.status == 1 and got.status[1].prev == "confirmed")
check("ready_to_pickup fires ready", #got.ready == 1)
check("readyCount is 1", p:readyCount() == 1)
check("ready sensor gives 1", env.sensors["paczki_ready"]:get() == 1)

answers["111"] = "delivered"
env.tick("inpost_paczki")
check("delivered fires delivered", #got.delivered == 1)
check("readyCount back to 0", p:readyCount() == 0)
check("delivered parcel stays until the next round", p:count() == 1)
env.tick("inpost_paczki")
check("then it is dropped", p:count() == 0)

--------------------------------------------------------------------------------
-- TRACK, UNTRACK, ERRORS
--------------------------------------------------------------------------------

answers["222"] = "out_for_delivery"
check("track adds a parcel", p:track("222") == true)
check("track again is false", p:track("222") == false)
check("track asks the API at once", requests[#requests] == "222")
check("a new parcel fires new", #got.new == 2 and got.new[2].parcel.status == "out_for_delivery")

check("kv keeps the parcels", type(env.kv["parcels:paczki"]) == "table" and env.kv["parcels:paczki"][1].number == "222")

check("untrack removes it", p:untrack("222") == true and p:count() == 0)
check("untrack of unknown is false", p:untrack("999") == false)

answers["404"] = "down"
p:track("404")
local _, res = env.tick("inpost_paczki")
check("an unreachable API does not crash, all failing is an error", res and res.err ~= nil)
check("lastError is kept", p:getState().lastError ~= nil)
p:untrack("404")
answers["404"] = nil

-- a handler that fails must not stop the others
local seen = false
p:on("new", function() error("boom") end)
p:on("new", function() seen = true end)
answers["333"] = "created"
p:track("333")
check("a failing handler does not block the next one", seen)

-- unsubscribe
local calls = 0
local off = p:on("status", function() calls = calls + 1 end)
off()
answers["333"] = "confirmed"
env.tick("inpost_paczki")
check("unsubscribe removes the handler", calls == 0)

-- restore after restart: the status is remembered, so no new event
check("state in KV survives", env.kv["parcels:paczki"] ~= nil)

-- a restarted instance with the same KV does not announce again
local plugin2 = dofile(here .. "/init.lua")
local again = plugin2:create({ id = "paczki", polling = false })
check("parcels come back from KV", again:count() == p:count())
check("statuses come back too, so readyCount is right at once", again:readyCount() == p:readyCount() and again:list()[1].status == p:list()[1].status)


--------------------------------------------------------------------------------
-- GMAIL
--------------------------------------------------------------------------------

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local function b64url(str)
    local out = {}
    for i = 1, #str, 3 do
        local a, b, c = str:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local idx = { n // 262144, (n // 4096) % 64, (n // 64) % 64, n % 64 }
        local chars = (c and 4) or (b and 3) or 2
        for j = 1, chars do out[#out + 1] = B64:sub(idx[j] + 1, idx[j] + 1) end
    end
    return table.concat(out)
end

check("sanity: test encoder matches a known value", b64url("Man") == "TWFu" and b64url("Ma") == "TWE")

check("bad gmail config is an error", not pcall(function() plugin:create({ id = "m0", gmail = { clientId = "a" } }) end))

mails["m1"] = {
    snippet = "Twoja paczka jest w drodze",
    payload = { mimeType = "multipart/alternative", parts = {
        { mimeType = "text/plain", body = { data = b64url("Numer paczki: 600000000000000000000001. Kod 1234") } },
        { mimeType = "text/html", body = { data = b64url("<b>600000000000000000000001</b> 123456789012345678901234567") } },
    } }
}
mails["m2"] = { snippet = "Brak numeru tutaj 12345", payload = { body = { data = b64url("nic") } } }

answers["600000000000000000000001"] = "confirmed"
local mp = plugin:create({
    id = "poczta",
    gmail = { clientId = "cid", clientSecret = "sec", refreshToken = "rt", query = "from:inpost.pl" },
})
check("a gmail poller is created", env.pollers["inpost_mail_poczta"] ~= nil and env.pollers["inpost_mail_poczta"].started)

local newFromMail = {}
mp:on("new", function(parcel) newFromMail[#newFromMail + 1] = parcel.number end)
env.tick("inpost_mail_poczta")
check("a token was fetched once", mailCalls.token == 1)
check("the number from the mail is tracked", mp:count() == 1 and mp:list()[1].number == "600000000000000000000001")
check("only 24-digit numbers count (27 digits ignored)", mp:count() == 1)
check("tracking started at once, so new fired", newFromMail[1] == "600000000000000000000001")

local fetched = mailCalls.get
env.tick("inpost_mail_poczta")
check("seen mails are not fetched again", mailCalls.get == fetched)
check("the token is reused", mailCalls.token == 1)
check("seen ids are kept in KV", type(env.kv["mailseen:poczta"]) == "table" and #env.kv["mailseen:poczta"] == 2)

mails["m3"] = { snippet = "x", payload = { body = { data = b64url("paczka 600000000000000000000002") } } }
answers["600000000000000000000002"] = "created"
env.tick("inpost_mail_poczta")
check("a new mail adds a new parcel", mp:count() == 2)

-- big mail bodies: the decoder must not overflow the stack (vCLU runtime limit)
local sizes = { 1, 100, 199, 200, 201, 5000, 40000, 40001, 60000 }
for i, n in ipairs(sizes) do
    local number = string.format("7%023d", i)
    mails["big" .. i] = { snippet = "x", payload = { body = { data = b64url(string.rep("ab ", n) .. number) } } }
end
local before = mp:count()
env.tick("inpost_mail_poczta")
check("long mail bodies are decoded in full, number at the end found", mp:count() == before + #sizes)

-- one broken mail must not stall the check, and is not retried forever
local broken = setmetatable({}, { __index = function() error("boom") end })
mails["zbroken"] = { snippet = "x", payload = broken }
local _, brokenRes = env.tick("inpost_mail_poczta")
check("a broken mail does not fail the whole check", brokenRes == nil or brokenRes.err == nil)
check("a broken mail is reported", mp:getState().mailError ~= nil and tostring(mp:getState().mailError):find("zbroken", 1, true) ~= nil)
local getsBefore = mailCalls.get
env.tick("inpost_mail_poczta")
check("a broken mail is marked seen, not fetched again", mailCalls.get == getsBefore)

tokenOk = false
mp._tokenValue = nil
local _, bad = env.tick("inpost_mail_poczta")
check("a token failure is reported, not thrown", bad and bad.err and tostring(bad.err):find("invalid_grant") ~= nil)
check("mailError is in the state", mp:getState().mailError ~= nil)
tokenOk = true

-- MQTT add
check("MQTT add topic is subscribed", type(subs["vclu/inpost/poczta/add"]) == "function")
answers["800000000000000000000009"] = "confirmed"
local c0 = mp:count()
subs["vclu/inpost/poczta/add"]("vclu/inpost/poczta/add", "800000000000000000000009")
check("MQTT add tracks the parcel", mp:count() == c0 + 1)


--------------------------------------------------------------------------------
-- WIZARD (API 2): settings, secrets, generated module
--------------------------------------------------------------------------------

-- a fresh copy of the plugin, as the loader makes it, with the wizard's settings
local wiz = dofile(here .. "/init.lua")
env.secrets.clientSecret = "SECRET_X"
env.secrets.refreshToken = "RT_Y"
wiz._init({ interval = 900, gmail = true, clientId = "cid-w", query = "from:inpost.pl newer_than:1d", mailInterval = 120 })

mails = { w1 = { snippet = "x", payload = { body = { data = b64url("numer 900000000000000000000001") } } } }
local wp = wiz:create({ id = "kreator" })
check("wizard: the mail poller starts without a gmail table", env.pollers["inpost_mail_kreator"] ~= nil and env.pollers["inpost_mail_kreator"].started)
check("wizard: status interval comes from the settings", env.pollers["inpost_kreator"] ~= nil)
env.tick("inpost_mail_kreator")
check("wizard: the token request uses the settings and the secrets", lastForm and lastForm.client_id == "cid-w" and lastForm.client_secret == "SECRET_X" and lastForm.refresh_token == "RT_Y")
check("wizard: the number from the mail is tracked", wp:count() == 1 and wp:list()[1].number == "900000000000000000000001")

-- secrets must not be stored in the object
local leaked = false
local function scan(v, depth)
    if depth > 3 then return end
    if type(v) == "string" then
        if v:find("SECRET_X", 1, true) or v:find("RT_Y", 1, true) then leaked = true end
    elseif type(v) == "table" then
        for k, x in pairs(v) do scan(k, depth + 1); scan(x, depth + 1) end
    end
end
scan(wp, 0)
check("wizard: no secret is kept in the object", leaked == false)

-- missing secrets: a message, no crash
env.secrets.refreshToken = nil
wp._tokenValue = nil
local _, noSecret = env.tick("inpost_mail_kreator")
check("wizard: missing secret is reported, not thrown", noSecret and noSecret.err and tostring(noSecret.err):find("brak danych", 1, true) ~= nil)
env.secrets.refreshToken = "RT_Y"

-- gmail = false switches the mail off even when the wizard enabled it
local nomail = wiz:create({ id = "bezpoczty", gmail = false })
check("gmail = false: no mail poller", env.pollers["inpost_mail_bezpoczty"] == nil)

-- wizard turned off: no mail poller unless a table is given
local off = dofile(here .. "/init.lua")
off._init({ gmail = false })
off:create({ id = "bez" })
check("wizard gmail off: no mail poller", env.pollers["inpost_mail_bez"] == nil)
check("a bad gmail value is an error", not pcall(function() off:create({ id = "zly", gmail = "tak" }) end))

-- MQTT permission refused: the plugin still works
local mqttBefore = Plugin.mqttSubscribe
function Plugin:mqttSubscribe() error('MQTT is not allowed for @vonxavier/inpost: allow "mqtt" in the plugin\'s permissions on the plugins page') end
local okNoMqtt, noMqtt = pcall(function() return off:create({ id = "bezmqtt" }) end)
check("MQTT not allowed does not break create()", okNoMqtt and noMqtt ~= nil)
Plugin.mqttSubscribe = mqttBefore

-- the code the wizard writes
local cfg = { outNew = "CLU1->DOU1", outReady = " CLU1.DOU2", outDelivered = "CLU1->DOU3", outWaiting1 = "CLU1->DOU4", outWaiting2 = "", outWaiting3 = "", outWaiting4 = "" }
local code = wiz._moduleCode(cfg, {})
check("module code is text", type(code) == "string" and #code > 200)
check("module code asks for the plugin by its id", code:find('Plugin.getPlugin("' .. wiz.id .. '")', 1, true) ~= nil)
check("module code carries the paths", code:find('"CLU1->DOU1"', 1, true) ~= nil and code:find('"CLU1->DOU4"', 1, true) ~= nil)
check("module code has no secret and no gmail data", code:find("SECRET_X", 1, true) == nil and code:find("RT_Y", 1, true) == nil and code:find("cid-w", 1, true) == nil)

-- run it against stub Grenton objects
local logs = {}
Logger = { getShared = function() return setmetatable({}, { __index = function(_, lvl) return function(self, msg) logs[#logs + 1] = lvl .. ": " .. msg end end }) end }
local function dout() local o = { v = 0, pulses = 0 } function o:setValue(x) self.v = x end function o:switchOn(ms) self.pulses = self.pulses + 1; self.ms = ms end return o end
local objs = { ["CLU1.DOU1"] = dout(), ["CLU1.DOU2"] = dout(), ["CLU1.DOU3"] = dout(), ["CLU1.DOU4"] = dout() }
_G["_"] = { get = function(self, path) local o = objs[path]; if not o then error("no such object " .. path) end; return o end }  -- not "_ =": a local _ is in scope above
local realGet = Plugin.getPlugin
Plugin.getPlugin = function(id) if id == wiz.id then return wiz end end
local f, loadErr = load(code)
check("module code compiles", f ~= nil)
env.kv["parcels:paczki"] = nil   -- a clean tracker for the module
env.kv["mailseen:paczki"] = nil
answers["900000000000000000000001"] = "confirmed"
local runOk, runErr = pcall(f)
check("module code runs", runOk)
local inst
for _, i in ipairs(wiz:getInstances()) do if i:getId() == "paczki" then inst = i end end
check("module created the 'paczki' tracker", inst ~= nil)
inst:track("900000000000000000000001")
check("module: new -> pulse of 1000 ms on the first output", objs["CLU1.DOU1"].pulses >= 1 and objs["CLU1.DOU1"].ms == 1000)
answers["900000000000000000000001"] = "ready_to_pickup"
env.tick("inpost_paczki")
check("module: ready -> pulse on the second output, level 1 on", objs["CLU1.DOU2"].pulses == 1 and objs["CLU1.DOU4"].v == 1)
answers["900000000000000000000001"] = "delivered"
env.tick("inpost_paczki")
check("module: delivered -> pulse on the third output, level 1 off", objs["CLU1.DOU3"].pulses == 1 and objs["CLU1.DOU4"].v == 0)

-- notifications in the vCLU app (module code, Cloud.notify)
local sent = {}
Cloud = { notify = function(o) sent[#sent + 1] = o; return "id" .. #sent end }
local ncode = wiz._moduleCode({ notifyApp = true, notifyNew = true, notifyTo = "admins" }, {})
check("notify settings are in the module", ncode:find('komu     = "admins"', 1, true) ~= nil)
Plugin.getPlugin = function(id) if id == wiz.id then return wiz end end
env.kv["parcels:paczki"] = nil
for _, i in ipairs(wiz:getInstances()) do i._parcels = {}; i._order = {}; i._handlers = { new = {}, status = {}, ready = {}, delivered = {}, pickup = {}, error = {} } end
wiz._instancesReset = true
answers["900000000000000000000002"] = "confirmed"
local nfn = load(ncode:gsub('inpost:create%({ id = "paczki" }%)', 'inpost:create({ id = "paczki2" })'))
check("notify module runs", pcall(nfn))
local inst2
for _, i in ipairs(wiz:getInstances()) do if i:getId() == "paczki2" then inst2 = i end end
inst2:track("900000000000000000000002")
check("notify: new parcel -> normal notification", #sent == 1 and sent[1].title == "Nowa paczka InPost" and sent[1].to == "admins" and sent[1].priority == "normal")
answers["900000000000000000000002"] = "ready_to_pickup"
env.tick("inpost_paczki2")
check("notify: ready -> high priority with the machine and a tag", #sent == 2 and sent[2].priority == "high" and sent[2].body:find("WAW01M", 1, true) ~= nil and sent[2].tag == "inpost-900000000000000000000002")
answers["900000000000000000000002"] = "delivered"
env.tick("inpost_paczki2")
check("notify: delivered -> notification", #sent == 3 and sent[3].title == "Paczka odebrana")
-- no cloud: logged once, nothing crashes
Cloud = { notify = function() return nil, "brak chmury" end }
logs = {}
answers["900000000000000000000003"] = "confirmed"
inst2:track("900000000000000000000003")
answers["900000000000000000000004"] = "confirmed"
inst2:track("900000000000000000000004")
local warns = 0
for _, l in ipairs(logs) do if l:find("powiadomienie nie poszlo", 1, true) then warns = warns + 1 end end
check("notify without cloud logs once", warns == 1)
-- notifications switched off
sent = {}
Cloud = { notify = function(o) sent[#sent + 1] = o; return "x" end }
local offcode = wiz._moduleCode({ notifyApp = false }, {})
check("notifyApp=false is in the module", offcode:find("wlaczone = false", 1, true) ~= nil)

-- an unknown number (404) is dropped after 3 misses, without a warning each time
answers["900000000000000000000009"] = nil
local pn = wiz:create({ id = "stare" })
logs = {}
local warnsBefore = 0
pn:track("900000000000000000000009")
check("404: still tracked after the first miss", pn:count() == 1)
env.tick("inpost_stare")
check("404: still tracked after the second miss", pn:count() == 1)
env.tick("inpost_stare")
check("404: dropped after the third miss", pn:count() == 0)
local noisy = false
for _, l in ipairs(logs) do if l:find("^warn") or l:find("^error") then noisy = true end end
check("404: no warn/error lines in the log", not noisy)

-- pickup details from the "parcel is waiting" mail (invented values)
local html = [[<html><head><style>.l{text-transform:uppercase} td{color:#000}</style></head><body>
<p>Numer paczki: <a href="x">600000000000000000000077</a></p>
<table><tr><td class="l">Numer telefonu</td></tr><tr><td><b>+48&nbsp;700&nbsp;111&nbsp;222</b></td></tr>
<tr><td class="l">Kod odbioru</td></tr><tr><td><b>987654</b></td></tr></table>
<h3>Do kiedy masz czas na odbiór?</h3><h2>Poniedziałek <br>14.12 Godz.12:24</h2><p>Po tym czasie wróci do Nadawcy.</p>
<h3>Twój Paczkomat</h3><p>Testowa 1, Miasto<br>TST01M</p></body></html>]]
mails["m7"] = { snippet = "InPost - Paczka juz na Ciebie czeka", payload = { mimeType = "text/html", body = { data = b64url(html) } } }
answers["600000000000000000000077"] = "ready_to_pickup"
local readyWith = {}
local pickups = {}
local kp = plugin:create({ id = "kod", gmail = { clientId = "cid", clientSecret = "sec", refreshToken = "rt", query = "from:inpost.pl" } })
kp:on("ready", function(parcel) readyWith[#readyWith + 1] = parcel.pickup end)
kp:on("pickup", function(parcel) pickups[#pickups + 1] = parcel.pickup end)
logs = {}
env.tick("inpost_mail_kod")
local kl
for _, x in ipairs(kp:list()) do if x.number == "600000000000000000000077" then kl = x end end
check("pickup: code, phone and deadline are read from the HTML mail", kl and kl.pickup and kl.pickup.code == "987654" and kl.pickup.phone == "+48700111222" and kl.pickup.until_ == "14.12 12:24")
check("pickup: stored in KV for a restart", env.kv["parcels:kod"] and env.kv["parcels:kod"][1].pickup and env.kv["parcels:kod"][1].pickup.code == "987654")
-- real HTTP is asynchronous (ready carries the details); the harness answers at once (pickup fires)
check("pickup: the details reach a handler, by 'ready' or by 'pickup'", (readyWith[1] and readyWith[1].code == "987654") or (pickups[1] and pickups[1].code == "987654"))
local leaked = false
for _, l in ipairs(logs) do if l:find("987654", 1, true) or l:find("700111222", 1, true) then leaked = true end end
check("pickup: the code and phone never reach the log", not leaked)
-- mail after the status: "pickup" fires
answers["600000000000000000000078"] = "ready_to_pickup"
mails["m8"] = { snippet = "x", payload = { body = { data = b64url("paczka 600000000000000000000078 ") } } }
env.tick("inpost_mail_kod")
local basePickups = #pickups
check("pickup: a mail without details fires no pickup event", basePickups <= 1)
kp:_setPickup("600000000000000000000078", { code = "111222", phone = "+48700000001" })
check("pickup: details after the status fire 'pickup'", #pickups == basePickups + 1 and pickups[#pickups].code == "111222")
kp:_setPickup("600000000000000000000078", { code = "111222" })
check("pickup: the same code twice fires once", #pickups == basePickups + 1)
answers["600000000000000000000078"] = "delivered"
env.tick("inpost_kod")
local gone
for _, x in ipairs(kp:list()) do if x.number == "600000000000000000000078" then gone = x end end
check("pickup: cleared after delivery", gone == nil or gone.pickup == nil)

-- module: the code appears in the notification only when asked for
sent = {}
Cloud = { notify = function(o) sent[#sent + 1] = o; return "x" end }
local function moduleWith(cfg, id)
    local c = wiz._moduleCode(cfg, {}):gsub('inpost:create%({ id = "paczki" }%)', 'inpost:create({ id = "' .. id .. '" })')
    Plugin.getPlugin = function(pid) if pid == wiz.id then return wiz end end
    assert(pcall(load(c)))
    for _, i in ipairs(wiz:getInstances()) do if i:getId() == id then return i end end
end
local mOff = moduleWith({ notifyApp = true, notifyNew = false, notifyCode = false }, "kodoff")
answers["600000000000000000000090"] = "ready_to_pickup"
mOff:track("600000000000000000000090")
mOff:_setPickup("600000000000000000000090", { code = "424242", phone = "+48700000002", until_ = "20.12 10:00" })
local leakedOff = false
for _, o in ipairs(sent) do if tostring(o.body):find("424242", 1, true) then leakedOff = true end end
check("notifyCode=false: no code in the notification", #sent >= 1 and not leakedOff)
sent = {}
local mOn = moduleWith({ notifyApp = true, notifyNew = false, notifyCode = true }, "kodon")
answers["600000000000000000000091"] = "ready_to_pickup"
mOn:track("600000000000000000000091")
sent = {}
mOn:_setPickup("600000000000000000000091", { code = "313131", phone = "+48700000003", until_ = "20.12 10:00" })
check("notifyCode=true: code, phone and deadline in the notification", #sent == 1 and sent[1].body:find("313131", 1, true) and sent[1].body:find("+48700000003", 1, true) and sent[1].body:find("20.12 10:00", 1, true))
Plugin.getPlugin = realGet

-- count of waiting parcels -> a user feature on the physical CLU (CLU:bind, no waiting)
local binds = {}
local fakeClu = { bind = function(self, name, obj, opts) binds[#binds + 1] = { name = name, obj = obj, opts = opts } end }
local realUnderscore = _G["_"]
_G["_"] = { get = function(self, path) if path == "CLU9" then return fakeClu end; return realUnderscore:get(path) end }
Plugin.getPlugin = function(id) if id == wiz.id then return wiz end end
local cluCode = wiz._moduleCode({ cluFeature = " CLU9->paczki_czeka ", cluScript = "PaczkiZmiana" }, {}):gsub('inpost:create%({ id = "paczki" }%)', 'inpost:create({ id = "klu" })')
check("CLU feature: normalised path is in the module", cluCode:find('clu = "CLU9", nazwa = "paczki_czeka", skrypt = "PaczkiZmiana"', 1, true) ~= nil)
check("CLU feature: module runs", pcall(load(cluCode)))
local klu
for _, i in ipairs(wiz:getInstances()) do if i:getId() == "klu" then klu = i end end
check("CLU feature: bound once, a number, with the script", #binds == 1 and binds[1].name == "paczki_czeka" and binds[1].opts.type == "number" and binds[1].opts.script == "PaczkiZmiana")
check("CLU feature: bound to the waiting-parcels sensor", binds[1] and klu and binds[1].obj == klu:sensor())
binds = {}
local noClu = wiz._moduleCode({ cluFeature = "" }, {}):gsub('inpost:create%({ id = "paczki" }%)', 'inpost:create({ id = "klu0" })')
check("CLU feature: empty field binds nothing", pcall(load(noClu)) and #binds == 0)
local badCode = wiz._moduleCode({ cluFeature = "to nie jest cecha" }, {}):gsub('inpost:create%({ id = "paczki" }%)', 'inpost:create({ id = "klu1" })')
check("CLU feature: a malformed value is skipped, no crash", pcall(load(badCode)) and #binds == 0)
-- an old vCLU without bind: a warning, no crash
fakeClu.bind = nil
logs = {}
local oldCode = wiz._moduleCode({ cluFeature = "CLU9.x" }, {}):gsub('inpost:create%({ id = "paczki" }%)', 'inpost:create({ id = "klu2" })')
check("CLU feature: no bind on the CLU is a warning", pcall(load(oldCode)))
local warnedBind = false
for _, l in ipairs(logs) do if l:find("nie ma bind", 1, true) then warnedBind = true end end
check("CLU feature: the warning names the missing bind", warnedBind)
_G["_"] = realUnderscore
Plugin.getPlugin = realGet

-- plugin missing: a log line, no crash
Plugin.getPlugin = function() return nil end
local before = #logs
check("module code survives a missing plugin", pcall(load(code)))
check("module code says the plugin is not loaded", #logs > before and logs[#logs]:find("nie jest wczytany", 1, true) ~= nil)
Plugin.getPlugin = realGet

plugin._cleanup()
wiz._cleanup()
check("cleanup stops pollers", env.pollers["inpost_paczki"].started == false and env.pollers["inpost_mail_poczta"].started == false)

--------------------------------------------------------------------------------
-- LOST CONNECTION: a warning, an error only when it lasts or needs the user
--------------------------------------------------------------------------------

local realTime, clock = os.time, 2000000000
os.time = function(x) if x then return realTime(x) end return clock end
local said = {}
function Plugin:log(level, msg) said[#said + 1] = level .. ": " .. msg end
local function count(level)
    local n = 0
    for _, l in ipairs(said) do if l:find("^" .. level) then n = n + 1 end end
    return n
end
local TIMEOUT = 'request failed: Post "https://oauth2.googleapis.com/token": context deadline exceeded'

mails = {}   -- the broken mail above would set mailError here too
local net = plugin:create({ id = "siec", gmail = { clientId = "c", clientSecret = "s", refreshToken = "r" } })
local failWith = nil
local realHttp = Plugin.httpRequest
function Plugin:httpRequest(req, cb)
    if failWith then cb({ err = failWith }) return end
    return realHttp(self, req, cb)
end
local function mailTick() net._tokenValue = nil return env.tick("inpost_mail_siec") end

failWith = TIMEOUT
local _, r1 = mailTick()
check("one timeout: a warning, no error", count("error") == 0 and count("warn") == 1)
check("the poller still hears about it and tries again", r1 and r1.err ~= nil)
clock = clock + 300 mailTick()
check("the next timeout does not repeat the warning", count("error") == 0 and count("warn") == 1)
failWith = nil
clock = clock + 10 mailTick()
check("back again: one info, no error", count("info") >= 1 and count("error") == 0 and net:getState().mailError == nil)

said = {} failWith = TIMEOUT
mailTick() clock = clock + 3500 mailTick()
check("just under an hour: no error yet", count("error") == 0)
clock = clock + 200 mailTick()
check("an hour without a connection is an error", count("error") == 1)
for _ = 1, 20 do clock = clock + 300 mailTick() end
check("and it is not repeated every check", count("error") == 1)
clock = clock + 86400 mailTick()
check("only once a day", count("error") == 2)

failWith = nil mailTick() said = {}
failWith = "Token has been expired or revoked." mailTick()
check("a refused login is an error at once", count("error") == 1)
mailTick()
check("a refused login is not repeated either", count("error") == 1)
failWith = nil mailTick() said = {}
failWith = TIMEOUT mailTick()
failWith = "invalid_grant" mailTick()
check("a refused login after a timeout is still an error at once", count("error") == 1)
failWith = nil mailTick()

said = {}
answers["555"] = "confirmed" net:track("555")
failWith = "timeout"
local onError = env.pollers["inpost_siec"].opts.onError
local _, r2 = env.tick("inpost_siec") onError(r2.err)
check("InPost not answering once is no error", count("error") == 0)
clock = clock + 3700 _, r2 = env.tick("inpost_siec") onError(r2.err)
check("InPost silent for an hour is an error", count("error") == 1)
failWith = nil env.tick("inpost_siec") said = {}
failWith = "timeout" _, r2 = env.tick("inpost_siec") onError(r2.err)
check("an answer starts the hour again", count("error") == 0)
failWith = nil
os.time, Plugin.httpRequest = realTime, realHttp

os.exit(harness.report())

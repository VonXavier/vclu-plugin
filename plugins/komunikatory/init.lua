-- @vonxavier/komunikatory (Plugin API 2)
-- Powiadomienia na WhatsApp i Messenger przez CallMeBot (api.callmebot.com).
-- Każda osoba ma własny klucz; klucze i numery nie trafiają do logów.
--
--   local k = Plugin.getPlugin("@vonxavier/komunikatory")
--   k:send("Brama otwarta")              -- do wszystkich
--   k:send("Pranie skończone", "Ania")   -- do jednej osoby

local VERSION = "0.2.1"
local API = {
    whatsapp = "https://api.callmebot.com/whatsapp.php",
    messenger = "https://api.callmebot.com/facebook/send.php",
}
local OSOBY = 4         -- vCLU daje pluginowi najwyżej 4 kanały powiadomień
local GAP_MS = 5000     -- odstęp między wysyłkami: darmowa usługa, pętla w automatyzacji jej nie zaleje
local QUEUE_MAX = 30
local TEXT_MAX = 1000

local plugin = Plugin:new("komunikatory", {
    name = "WhatsApp i Messenger",
    version = VERSION,
    description = "WhatsApp and Messenger notifications through CallMeBot"
})
if type(plugin.notifyChannel) ~= "function" then
    error("@vonxavier/komunikatory needs vclu 1.17 or newer", 0)
end

local people = {}
local slots = {}        -- numer osoby z konfiguracji -> odbiorca
local channels = {}     -- zarejestrowane kanały na stronie Powiadomienia
local queue, busy, timer = {}, false, nil
local state = { sent = 0, failed = 0, lastError = nil }

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local function fail(text)
    state.lastError = text
    plugin:log("warn", text)
    return nil, text
end

local function callback(done, ok, err)
    if not done then return end
    local called, cerr = pcall(done, ok, err)
    if not called then plugin:log("warn", "callback: " .. tostring(cerr)) end
end

local pump

local function deliver(job, finished)
    local p = job.person
    local query = { apikey = p.key }
    if p.channel == "whatsapp" then query.phone = p.phone end
    query[job.image and "image" or "text"] = job.image or job.text
    plugin:httpRequest({ url = plugin:url(API[p.channel], query), timeout = 30000, parseJson = "never" }, function(resp)
        local body = tostring(resp.body or ""):lower()
        -- the error text may hold the request URL with the key: only the status is reported
        if resp.err or not resp.ok then
            finished(false, p.name .. ": CallMeBot nie przyjął wiadomości (HTTP " .. tostring(resp.status) .. ")")
        elseif body:find("invalid", 1, true) then
            finished(false, p.name .. ": CallMeBot odrzucił klucz lub numer")
        else
            finished(true)
        end
    end)
end

pump = function()
    if busy then return end
    local job = table.remove(queue, 1)
    if not job then return end
    busy = true
    deliver(job, function(ok, err)
        if ok then
            state.sent = state.sent + 1
        else
            state.failed = state.failed + 1
            fail(err)
        end
        callback(job.done, ok, err)
        timer = plugin:setTimeout(GAP_MS, function()
            timer, busy = nil, false
            pump()
        end)
    end)
end

local function recipients(to)
    if to == nil or trim(to) == "" or to == "all" then return people end
    local wanted, out = trim(to):lower(), {}
    for _, p in ipairs(people) do
        if p.name:lower() == wanted then out[#out + 1] = p end
    end
    return out
end

local function enqueue(to, text, image, done)
    local list = recipients(to)
    if #list == 0 then
        return fail(#people == 0 and "brak odbiorców (uzupełnij konfigurację wtyczki)"
            or ("nie ma odbiorcy: " .. tostring(to)))
    end
    if image then
        local only = {}
        for _, p in ipairs(list) do
            if p.channel == "messenger" then only[#only + 1] = p end
        end
        if #only == 0 then return fail("obrazek można wysłać tylko na Messengera") end
        list = only
    end
    if #queue + #list > QUEUE_MAX then return fail("kolejka pełna, pomijam wiadomość") end
    for _, p in ipairs(list) do
        queue[#queue + 1] = { person = p, text = text, image = image, done = done }
    end
    pump()
    return #list
end

--- Wyślij tekst. to: imię z konfiguracji, nil lub "all" = wszyscy.
-- @param done opcjonalna function(ok, err), wywoływana dla każdego odbiorcy
-- @return liczba odbiorców w kolejce albo nil, błąd
function plugin:send(text, to, done)
    if type(to) == "function" then done, to = to, nil end
    text = trim(text)
    if text == "" then return fail("pusta wiadomość") end
    if #text > TEXT_MAX then return fail("wiadomość dłuższa niż " .. TEXT_MAX .. " bajtów") end
    return enqueue(to, text, nil, done)
end

--- Wyślij obrazek spod publicznego adresu (tylko odbiorcy na Messengerze).
function plugin:sendImage(url, to, done)
    if type(to) == "function" then done, to = to, nil end
    url = trim(url)
    if not url:match("^https?://") then return fail("adres obrazka musi zaczynać się od http:// lub https://") end
    return enqueue(to, nil, url, done)
end

function plugin:getState()
    local names = {}
    for _, p in ipairs(people) do names[#names + 1] = p.name .. " (" .. p.channel .. ")" end
    return { recipients = names, queued = #queue, sent = state.sent, failed = state.failed,
        lastError = state.lastError }
end

-- tekst przycięty do TEXT_MAX bajtów, bez rozcinania znaku UTF-8
local function clip(s)
    if #s <= TEXT_MAX then return s end
    local cut = TEXT_MAX
    while cut > 0 and s:byte(cut + 1) >= 0x80 and s:byte(cut + 1) < 0xC0 do cut = cut - 1 end
    return s:sub(1, cut)
end

-- Kanał na stronie Powiadomienia (vCLU 1.17). vCLU oczekuje odpowiedzi od razu, a wysyłka trwa,
-- więc true znaczy „przyjęto do kolejki”; błąd CallMeBot widać w „Ostatni błąd”.
local function register(i, p)
    if channels[i] then return end
    local label = (p.channel == "whatsapp" and "WhatsApp: " or "Messenger: ") .. p.name
    while #label > 40 do label = label:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") end
    local ok, err = pcall(function()
        plugin:notifyChannel("osoba" .. i, { label = label, send = function(msg)
            local person = slots[i]
            if not person then return false, "ta osoba nie jest skonfigurowana" end
            if #queue >= QUEUE_MAX then return false, "kolejka pełna" end
            local text = msg.title
            if msg.body and msg.body ~= "" then text = text .. "\n" .. msg.body end
            queue[#queue + 1] = { person = person, text = clip(text) }
            pump()
            return true
        end })
    end)
    if ok then channels[i] = true else fail("kanał powiadomień: " .. tostring(err)) end
end

local function test(to)
    return plugin:send("Test powiadomień z vCLU", to)
end

plugin:action("send", function(p)
    local n, err = plugin:send(p.text, p.to)
    if not n then return nil, err end
    return { text = "Wiadomość w kolejce, odbiorców: " .. n }
end)

plugin:action("status", function() return plugin:getState() end)

local function buildPage()
    if type(plugin.dashboard) ~= "function" then return end
    local section = plugin:dashboard("test"):icon("chat-dots"):auth("session"):poll(3)
        :section("WhatsApp i Messenger", "chat-dots")
        :status("sent", "Wysłane", "send", function() return tostring(state.sent) end)
        :status("error", "Ostatni błąd", "exclamation-triangle", function() return state.lastError or "brak" end)
    for i, p in ipairs(people) do
        local name = p.name
        section = section:button("test" .. i, "Test: " .. name, "send", function() test(name) end)
    end
    section:build()
end

plugin:onInit(function(cfg)
    cfg = cfg or {}
    people, slots, queue = {}, {}, {}
    for i = 1, OSOBY do
        local name = trim(cfg["name" .. i])
        if name ~= "" then
            local channel = cfg["channel" .. i] == "whatsapp" and "whatsapp" or "messenger"
            local key = trim(plugin:secret("key" .. i))
            local phone = trim(cfg["phone" .. i]):gsub("[%s%-%(%)]", "")
            if key == "" then
                fail(name .. ": brak klucza API, pomijam")
            elseif channel == "whatsapp" and not phone:match("^%+?%d%d%d%d%d%d%d%d+$") then
                fail(name .. ": zły numer WhatsApp, pomijam")
            else
                local person = { name = name, channel = channel, key = key, phone = phone }
                people[#people + 1] = person
                slots[i] = person
                register(i, person)
            end
        end
    end
    buildPage()
    plugin:log("info", "odbiorców: " .. #people)
end)

plugin:onCleanup(function()
    if timer then plugin:clearTimer(timer) end
    timer, busy, queue = nil, false, {}
end)

function plugin:getVersion() return VERSION end

return plugin

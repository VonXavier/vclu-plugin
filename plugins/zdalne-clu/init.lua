--[[
    Zdalne CLU (@vonxavier/zdalne-clu, Plugin API 2)

    Reguły "gdy X, zrób Y" na obiektach zdalnych CLU (fizyczne Grentony i inne vCLU) bez pisania kodu.
    vCLU robi z obiektów CLU proxy (RemoteSwitch, RemoteLight, RemoteCover...), które mają get/set/execute
    i zdarzenie onChange. Kreator zbiera reguły w tabeli, a ten plugin pisze z nich moduł:

        local REGULY = {
            { nazwa = "Ruch w holu", wyzwalacz = "on", zrodlo = "CLU221000290.DIN0001",
              akcja = "pulse", cel = "CLU221000290.DOU5048", czas = 120 },
        }
        -- + silnik: onChange na źródłach, zegar dla reguł "o godzinie", akcje na celach

    Cechy użytkownika CLU (get/set po nazwie) wymagają vCLU 1.11+, nazwy funkcji CLU są wołane przez
    execute(0, "funkcja()") (bez "return", CLU dokleja go sam).
]]

local VERSION = "0.2.2"

local plugin = Plugin:new("zdalne-clu", {
    name = "Zdalne CLU",
    version = VERSION,
    description = "Rules on remote CLU objects without code"
})
if type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/zdalne-clu needs vclu 1.13 or newer", 0)
end

local TRIGGERS = { on = true, off = true, change = true, above = true, below = true, time = true }
local ACTIONS = {
    on = true, off = true, toggle = true, pulse = true, set = true, copy = true,
    feature = true, script = true, notify = true,
}
local NEEDS_TARGET = { on = true, off = true, toggle = true, pulse = true, set = true, copy = true }

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end
local function q(s) return string.format("%q", tostring(s or "")) end

-- "CLU->DOU" (zapis z Object Managera) i spacje zamieniamy na "CLU.DOU"
local function path(s)
    return (trim(s):gsub("%s", ""):gsub("%-%>", "."))
end

local function num(v, default)
    local n = tonumber(v)
    if n == nil then return default end
    return n
end

-- Zwraca wiersz modułu albo nil i powód, dla którego reguła jest pomijana.
local function ruleLine(r, i)
    local name = trim(r.name)
    if name == "" then name = "Reguła " .. i end
    local trig = tostring(r.trigger or "")
    local act = tostring(r.action or "")
    if not TRIGGERS[trig] then return nil, name .. ": brak wyzwalacza" end
    if not ACTIONS[act] then return nil, name .. ": brak akcji" end

    local f = { "nazwa = " .. q(name), "wyzwalacz = " .. q(trig), "akcja = " .. q(act) }

    if trig == "time" then
        local h, m = trim(r.time):match("^(%d%d?):(%d%d)$")
        h, m = tonumber(h), tonumber(m)
        if not h or h > 23 or m > 59 then return nil, name .. ": godzina w formacie GG:MM, np. 06:30" end
        f[#f + 1] = "godzina = " .. q(string.format("%02d:%02d", h, m))
    else
        local src = path(r.source)
        if src == "" then return nil, name .. ": brak obiektu wyzwalającego" end
        f[#f + 1] = "zrodlo = " .. q(src)
        if trig == "above" or trig == "below" then
            f[#f + 1] = "prog = " .. tostring(num(r.level, 0))
        end
    end

    if NEEDS_TARGET[act] then
        local dst = path(r.target)
        if dst == "" then return nil, name .. ": brak obiektu docelowego" end
        f[#f + 1] = "cel = " .. q(dst)
    end
    if act == "set" then
        local v = tonumber(trim(r.value))
        if v == nil then return nil, name .. ": „Ustaw wartość” potrzebuje liczby" end
        f[#f + 1] = "wartosc = " .. tostring(v)
    elseif act == "pulse" then
        f[#f + 1] = "czas = " .. tostring(math.max(0.1, num(r.seconds, 1)))
    elseif act == "feature" then
        local clu, feat = path(r.feature):match("^([%w_]+)%.([%w_]+)$")
        if not clu then return nil, name .. ": cecha w formie CLU.nazwa, np. CLU221000290.temp_zadana" end
        f[#f + 1] = "clu = " .. q(clu)
        f[#f + 1] = "cecha = " .. q(feat)
        f[#f + 1] = "wartosc = " .. q(trim(r.value))
    elseif act == "script" then
        local clu, fn = path(r.script):match("^([%w_]+)%.([%a_][%w_]*)%(?%)?$")
        if not clu then return nil, name .. ": funkcja w formie CLU.nazwa, np. CLU221000290.Swiatla_All_Off" end
        f[#f + 1] = "clu = " .. q(clu)
        f[#f + 1] = "funkcja = " .. q(fn)
        -- Domyślnie wysyłamy bez czekania na odpowiedź (executeNoReply): skrypt CLU zwykle nic nie zwraca,
        -- a czekanie blokuje vCLU do 5 s i zgłasza błąd, gdy CLU nie odpowie.
        if r.wait == true then f[#f + 1] = "czekaj = true" end
    elseif act == "notify" then
        local text = trim(r.value)
        if text == "" then text = name end
        f[#f + 1] = "tekst = " .. q(text)
    end

    local delay = num(r.delay, 0)
    if delay > 0 then f[#f + 1] = "opoznienie = " .. tostring(delay) end

    return "    { " .. table.concat(f, ", ") .. " },"
end

local ENGINE = [==[

-- Od vCLU 1.17 powiadomienie ma nadawcę "zdalne-clu" (strona Powiadomienia: kanały i wyciszenie),
-- gdy idzie do wszystkich; do wybranych osób i na starszym vCLU idzie jak dotąd przez Cloud.notify
local function wyslijPowiadomienie(n)
    if Notify and Notify.new and (n.to == nil or n.to == "all") then
        local p = Notify.new(n.title):from("zdalne-clu"):body(n.body):priority(n.priority or "normal")
        if n.tag then p:tag(n.tag) end
        return p:send()
    end
    if not (Cloud and Cloud.notify) then return nil, "brak Cloud.notify" end
    return Cloud.notify(n)
end

local log = Logger:getShared()
local function info(t) log:info("[Zdalne CLU] " .. t) end
local function warn(t) log:warn("[Zdalne CLU] " .. t) end

local function obiekt(sciezka)
    local ok, o = pcall(function() return _:get(sciezka) end)
    if ok and o ~= nil then return o end
    local g = rawget(_G, sciezka)            -- samo CLU jest globalem, np. CLU221000290
    if g ~= nil then return g end
    return nil
end

local function liczba(v)
    if type(v) == "boolean" then return v and 1 or 0 end
    return tonumber(v)
end

local function wartosc(o)
    local ok, v = pcall(function()
        if o.getValue then return o:getValue() end
        return o:get(0)
    end)
    return ok and liczba(v) or nil
end

local function ustaw(o, v)
    if o.setValue then o:setValue(v) else o:set(0, v) end
end

local function wlacz(o) if o.switchOn then o:switchOn() else ustaw(o, 1) end end
local function wylacz(o) if o.switchOff then o:switchOff() else ustaw(o, 0) end end

local function po(sekundy, fn)
    if sekundy and sekundy > 0 then
        if setTimeout then setTimeout(fn, math.floor(sekundy * 1000)) return end
        warn("brak setTimeout w tej wersji vCLU: akcja bez opóźnienia")
    end
    fn()
end

local AKCJE = {
    on = function(r) wlacz(r._cel) end,
    off = function(r) wylacz(r._cel) end,
    toggle = function(r)
        if r._cel.toggle then r._cel:toggle()
        elseif (wartosc(r._cel) or 0) ~= 0 then wylacz(r._cel) else wlacz(r._cel) end
    end,
    pulse = function(r)
        wlacz(r._cel)
        po(r.czas, function() wylacz(r._cel) end)
    end,
    set = function(r) ustaw(r._cel, r.wartosc) end,
    copy = function(r, v) if v ~= nil then ustaw(r._cel, v) end end,
    feature = function(r)
        local clu = obiekt(r.clu)
        if not clu then return warn(r.nazwa .. ": nie ma " .. r.clu) end
        local v = tonumber(r.wartosc) or r.wartosc
        local ok, err = pcall(function() return clu:set(r.cecha, v) end)
        if not ok then warn(r.nazwa .. ": cecha " .. r.cecha .. ": " .. tostring(err)) end
    end,
    script = function(r)
        local clu = obiekt(r.clu)
        if not clu then return warn(r.nazwa .. ": nie ma " .. r.clu) end
        local skrypt = r.funkcja .. "()"         -- bez "return": CLU dokleja go sam
        if r.czekaj or not clu.executeNoReply then
            clu:execute(0, skrypt)               -- czeka na odpowiedź (do 5 s)
        else
            clu:executeNoReply(0, skrypt)        -- domyślnie: wyślij i nie czekaj
        end
    end,
    notify = function(r, v)
        local tekst = r.tekst:gsub("{wartosc}", tostring(v == nil and "" or v))
        local _, err = wyslijPowiadomienie{ title = r.nazwa, body = tekst, to = "all" }
        if err then warn("powiadomienie: " .. tostring(err)) end
    end,
}

local function wykonaj(r, v)
    po(r.opoznienie, function()
        local ok, err = pcall(AKCJE[r.akcja], r, v)
        if ok then info(r.nazwa .. " -> " .. r.akcja)
        else warn(r.nazwa .. ": " .. tostring(err)) end
    end)
end

-- Czy zmiana stary -> nowy spełnia wyzwalacz. Progi działają przy przekroczeniu, nie przy każdej zmianie.
local function pasuje(r, nowy, stary)
    if r.wyzwalacz == "change" then return nowy ~= stary end
    if nowy == nil then return false end
    if r.wyzwalacz == "on" then return nowy ~= 0 and (stary == nil or stary == 0) end
    if r.wyzwalacz == "off" then return nowy == 0 and stary ~= 0 end
    if r.wyzwalacz == "above" then return nowy > r.prog and not (stary ~= nil and stary > r.prog) end
    if r.wyzwalacz == "below" then return nowy < r.prog and not (stary ~= nil and stary < r.prog) end
    return false
end

local zegar = {}
local aktywne = 0

for _, r in ipairs(REGULY) do
    local ok = true
    if r.cel then
        r._cel = obiekt(r.cel)
        if not r._cel then warn(r.nazwa .. ": nie ma obiektu " .. r.cel .. " (Debug -> Registry)") ok = false end
    end
    if ok and r.wyzwalacz == "time" then
        zegar[#zegar + 1] = r
        aktywne = aktywne + 1
    elseif ok then
        local zr = obiekt(r.zrodlo)
        if not zr then
            warn(r.nazwa .. ": nie ma obiektu " .. r.zrodlo .. " (Debug -> Registry)")
        else
            local ostatni = wartosc(zr)
            zr:onChange(function(nowy, stary)
                nowy = liczba(nowy)
                stary = liczba(stary)
                if stary == nil then stary = ostatni end
                ostatni = nowy
                if pasuje(r, nowy, stary) then wykonaj(r, nowy) end
            end)
            aktywne = aktywne + 1
        end
    end
end

if #zegar > 0 then
    local ostatniDzien = {}
    setInterval(function()
        local teraz, dzien = os.date("%H:%M"), os.date("%Y-%m-%d")
        for i, r in ipairs(zegar) do
            if r.godzina == teraz and ostatniDzien[i] ~= dzien then
                ostatniDzien[i] = dzien
                wykonaj(r, nil)
            end
        end
    end, 20000)
end

info("aktywne reguły: " .. aktywne .. " z " .. #REGULY)
]==]

plugin:onInit(function()
    plugin:log("info", "Zdalne CLU " .. VERSION)
end)

plugin:moduleCode(function(cfg, rows)
    rows = rows or (cfg and cfg.devices) or {}
    local out = {
        "-- Zdalne CLU (plugin @vonxavier/zdalne-clu " .. VERSION .. "), wygenerowane przez kreator.",
        "-- Zmiany: Pluginy → Zdalne CLU → Konfiguruj. Ręczne poprawki znikną przy następnym zapisie kreatora.",
        "",
        "local REGULY = {",
    }
    local skipped = {}
    for i, r in ipairs(rows) do
        if r.enabled ~= false then
            local line, why = ruleLine(r, i)
            if line then out[#out + 1] = line else skipped[#skipped + 1] = why end
        end
    end
    out[#out + 1] = "}"
    for _, why in ipairs(skipped) do
        out[#out + 1] = "-- pominięta: " .. why
        plugin:log("warn", "pominięta reguła: " .. why)
    end
    out[#out + 1] = ENGINE
    return table.concat(out, "\n")
end)

function plugin:getVersion()
    return VERSION
end

return plugin

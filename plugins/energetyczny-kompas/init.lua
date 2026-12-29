-- @vonxavier/energetyczny-kompas (Plugin API 2)
-- Dane z Energetycznego Kompasu (energetycznykompas.pl, PSE). Strona pokazuje dane z publicznego API
-- raportów PSE (api.raporty.pse.pl, bez klucza); plugin pyta to API wprost.
-- Plugin pobiera dane, a moduł pisany przez kreator robi z nich czujniki i sygnały dla Grentona.
--
--   pdgsz       zalecenie na każdą godzinę doby (usage_fcst: 0 zużywaj, 1 normalnie, 2 oszczędzaj, 3 ogranicz)
--   his-wlk-cal generacja i zapotrzebowanie co 15 minut (jg konwencjonalna, wi wiatr, pv fotowoltaika, demand)

local VERSION = "0.2.0"

local plugin = Plugin:new("energetyczny-kompas", {
    name = "Energetyczny Kompas",
    version = VERSION,
    description = "PSE Energetyczny Kompas: peak hours and generation"
})
if type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/energetyczny-kompas needs vclu 1.13 or newer", 0)
end

local API = "https://api.raporty.pse.pl/api/"
local interval = 600
local dane = { okno = {} }      -- ostatni komplet danych
local odczyt = 0                -- czas ostatniego udanego pobrania

local function dzien(offset) return os.date("%Y-%m-%d", os.time() + offset * 86400) end
local function godzina(offset) return os.date("%Y-%m-%d %H:00", os.time() + offset * 3600) end

local function zapytanie(raport, filtr, cb)
    plugin:httpRequest({
        url = plugin:url(API .. raport, { ["$filter"] = filtr, ["$orderby"] = "dtime asc", ["$first"] = "300" }),
        timeout = 15000,
        parseJson = "success"
    }, function(resp)
        if resp.err or type(resp.json) ~= "table" or type(resp.json.value) ~= "table" then
            return cb(nil, resp.err or ("HTTP " .. tostring(resp.status)))
        end
        cb(resp.json.value)
    end)
end

-- Zalecenia: dla każdej godziny bierzemy wpis aktywny, a gdyby filtr nie zadziałał, najnowszy opublikowany
local function zalecenia(wiersze)
    local po_godzinie = {}
    for _, r in ipairs(wiersze) do
        local k = tostring(r.dtime or ""):sub(1, 13)
        local u = tonumber(r.usage_fcst)
        if k ~= "" and u then
            local stary = po_godzinie[k]
            local lepszy = not stary
                or (r.is_active == true and stary.aktywny ~= true)
                or (r.is_active == stary.aktywny and tostring(r.publication_ts or "") > stary.pub)
            if lepszy then po_godzinie[k] = { u = u, aktywny = r.is_active == true, pub = tostring(r.publication_ts or "") } end
        end
    end
    return po_godzinie
end

local function ostatni_pomiar(wiersze)
    for i = #wiersze, 1, -1 do
        local r = wiersze[i]
        if tonumber(r.demand) and tonumber(r.wi) and tonumber(r.pv) and tonumber(r.jg) then return r end
    end
    return nil
end

local function pobierz(done)
    local zostalo, blad = 2, nil
    local nowe = { okno = {} }
    local function koniec()
        zostalo = zostalo - 1
        if zostalo > 0 then return end
        if blad and not nowe.pomiar and next(nowe.okno) == nil then
            plugin:log("warn", "PSE: " .. tostring(blad))
            return done(false)
        end
        if nowe.pomiar or next(nowe.okno) ~= nil then
            nowe.czas = os.time()
            dane = nowe
            odczyt = nowe.czas
        end
        done(true)
    end

    zapytanie("pdgsz", "business_date ge '" .. dzien(0) .. "' and is_active eq true", function(w, err)
        if not w then blad = "pdgsz: " .. tostring(err) else nowe.okno = zalecenia(w) end
        koniec()
    end)
    zapytanie("his-wlk-cal", "business_date ge '" .. dzien(-1) .. "'", function(w, err)
        if not w then blad = "his-wlk-cal: " .. tostring(err) else nowe.pomiar = ostatni_pomiar(w) end
        koniec()
    end)
end

plugin:onInit(function(cfg)
    cfg = cfg or {}
    interval = plugin:coerceNumber(cfg.interval, 600)
    if interval < 120 then interval = 120 end
    plugin:log("info", "Energetyczny Kompas " .. VERSION)
    plugin:poller("energetyczny_kompas", {
        interval = interval * 1000,
        immediate = true,
        timeout = 30000,
        retry = { maxAttempts = 2, backoff = 5000 },
        onTick = function(done) pobierz(done) end,
        onError = function(err) plugin:log("error", "PSE: " .. tostring(err)) end
    }):start()
end)

--- Zalecenie na godzinę: 0 zużywaj, 1 normalnie, 2 oszczędzaj, 3 ogranicz (nil: brak danych)
-- @param offset number 0 = bieżąca godzina, 1 = następna
function plugin:zalecenie(offset)
    local w = dane.okno[godzina(offset or 0):sub(1, 13)]
    return w and w.u or nil
end

--- Ostatni pomiar generacji: { demand, jg, wi, pv, udzial, dtime } w MW i % (nil: brak danych)
function plugin:pomiar()
    local r = dane.pomiar
    if not r then return nil end
    local demand, wi, pv, jg = tonumber(r.demand), tonumber(r.wi), tonumber(r.pv), tonumber(r.jg)
    return {
        demand = demand, jg = jg, wi = wi, pv = pv,
        udzial = demand > 0 and math.floor((wi + pv) / demand * 1000 + 0.5) / 10 or 0,
        dtime = r.dtime
    }
end

--- Sekundy od ostatniego udanego pobrania (nil: jeszcze nie było)
function plugin:wiek()
    return odczyt > 0 and (os.time() - odczyt) or nil
end

local function q(s) return string.format("%q", tostring(s or "")) end

local ENGINE = [==[
local K = Plugin.getPlugin("@vonxavier/energetyczny-kompas")
if not K then
    return Logger:getShared():warn("[Kompas] brak pluginu @vonxavier/energetyczny-kompas")
end
local function log(poziom, tekst) Logger:getShared()[poziom](Logger:getShared(), "[Kompas] " .. tekst) end

local NAZWY = { [0] = "zużywaj", [1] = "normalnie", [2] = "oszczędzaj", [3] = "ogranicz" }

-- Od vCLU 1.17 powiadomienie ma nadawcę "energetyczny-kompas" (strona Powiadomienia: kanały i wyciszenie),
-- gdy idzie do wszystkich; do wybranych osób i na starszym vCLU idzie jak dotąd przez Cloud.notify
local function wyslijPowiadomienie(n)
    if Notify and Notify.new and (n.to == nil or n.to == "all") then
        local p = Notify.new(n.title):from("energetyczny-kompas"):body(n.body):priority(n.priority or "normal")
        if n.tag then p:tag(n.tag) end
        return p:send()
    end
    if not (Cloud and Cloud.notify) then return nil, "brak Cloud.notify" end
    return Cloud.notify(n)
end

local function obiekt(nazwa)
    local sciezka = SCIEZKI[nazwa]
    if not sciezka or sciezka == "" then return nil end
    sciezka = sciezka:gsub("%s", ""):gsub("%-%>", ".")
    local ok, o = pcall(function() return _:get(sciezka) end)
    if not ok or o == nil then
        log("warn", "nie znaleziono obiektu " .. sciezka .. " (" .. nazwa .. "), sprawdz w Debug -> Registry")
        return nil
    end
    return o
end
local outSave, outUse = obiekt("oszczedzaj"), obiekt("uzywaj")

local kafle = {}
local function kafel(klucz, nazwa, jednostka)
    if not (KAFELKI and VirtualSensor and expose) then return end
    local ok, err = pcall(function()
        local o = VirtualSensor:new("kompas_" .. klucz, { persist = false })
        expose(o, "number", { path = "kompas." .. klucz, name = "Kompas: " .. nazwa,
            readonly = true, unit = jednostka, state_class = "measurement" })
        kafle[klucz] = o
    end)
    if not ok then log("warn", nazwa .. ": kafelek: " .. tostring(err)) end
end
kafel("teraz", "zalecenie teraz (0 zużywaj, 1 normalnie, 2 oszczędzaj, 3 ogranicz)")
kafel("za_godzine", "zalecenie za godzinę (0-3)")
kafel("zapotrzebowanie", "zapotrzebowanie KSE", "MW")
kafel("wiatr", "wiatr", "MW")
kafel("pv", "fotowoltaika", "MW")
kafel("konwencjonalna", "generacja konwencjonalna", "MW")
kafel("udzial", "wiatr i PV w zapotrzebowaniu", "%")

local function wartosc(klucz, v)
    if v ~= nil and kafle[klucz] then pcall(function() kafle[klucz]:setValue(v) end) end
end
local function wyjscie(o, stan)
    if o then pcall(function() o:setValue(stan and 1 or 0) end) end
end

local poprzednie
local function odswiez()
    local teraz, nastepna = K:zalecenie(0), K:zalecenie(1)
    local p = K:pomiar()
    wartosc("teraz", teraz)
    wartosc("za_godzine", nastepna)
    if p then
        wartosc("zapotrzebowanie", p.demand); wartosc("wiatr", p.wi); wartosc("pv", p.pv)
        wartosc("konwencjonalna", p.jg); wartosc("udzial", p.udzial)
    end
    if teraz == nil then return end
    wyjscie(outSave, teraz >= 2)
    wyjscie(outUse, teraz == 0)
    if poprzednie ~= nil and teraz ~= poprzednie then
        log("info", "zalecenie: " .. NAZWY[poprzednie] .. " -> " .. NAZWY[teraz])
        if POWIADOM and teraz ~= 1 then
            wyslijPowiadomienie{ title = "Energetyczny Kompas", body = "Teraz: " .. NAZWY[teraz], to = "all" }
        end
    end
    poprzednie = teraz
end

setTimeout(odswiez, 20 * 1000)       -- plugin dopiero pobiera pierwsze dane
setInterval(odswiez, 60 * 1000)
log("info", "uruchomiono")
]==]

plugin:moduleCode(function(cfg)
    cfg = cfg or {}
    return table.concat({
        "-- Energetyczny Kompas (plugin @vonxavier/energetyczny-kompas " .. VERSION .. "), wygenerowane przez kreator.",
        "-- Zmiany: Pluginy → Energetyczny Kompas → Konfiguruj. Ręczne poprawki znikną przy następnym zapisie kreatora.",
        "local KAFELKI = " .. tostring(cfg.tiles ~= false),
        "local POWIADOM = " .. tostring(cfg.notify == true),
        "local SCIEZKI = { oszczedzaj = " .. q(cfg.outSave) .. ", uzywaj = " .. q(cfg.outUse) .. " }",
        ENGINE
    }, "\n")
end)

function plugin:getVersion() return VERSION end

--------------------------------------------------------------------------------
-- Kafel „zużywaj / oszczędzaj”: section:widget("energetyczny-kompas.kompas", "kompas", "Kompas")
--------------------------------------------------------------------------------
if type(plugin.widget) == "function" then
    local HASLO = { [0] = "Zużywaj", [1] = "Normalnie", [2] = "Oszczędzaj", [3] = "Ogranicz" }

    local function barwa()
        return Draw.bind("level", { map = { [0] = "#3fae6b", [1] = "$text", [2] = "#e8a33d", [3] = "#d9534f", ["else"] = "$text2" } })
    end

    plugin:widget("kompas", {
        draw = function(s)
            s:size(320, 130)
            s:text{ x = 16, y = 22, text = "Energetyczny Kompas", size = 12, fill = "$text2", align = "left" }
            s:text{ x = 160, y = 60, text = Draw.bind("now"), size = 34, weight = 700, fill = barwa(), maxW = 290 }
            s:text{ x = 160, y = 94, text = Draw.bind("next"), size = 13, maxW = 290 }
            s:text{ x = 160, y = 114, text = Draw.bind("share"), size = 12, fill = "$text2", maxW = 290 }
        end,
        values = function()
            local teraz, potem = plugin:zalecenie(0), plugin:zalecenie(1)
            local p = plugin:pomiar()
            return {
                level = teraz or -1,
                now = HASLO[teraz] or "brak danych",
                next = HASLO[potem] and ("za godzinę: " .. HASLO[potem]:lower()) or "",
                share = p and ("wiatr i słońce: " .. tostring(p.udzial) .. "% zapotrzebowania") or ""
            }
        end,
    })
end

return plugin

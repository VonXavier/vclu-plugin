--[[
    Strażnik CLU (@vonxavier/straznik-clu, Plugin API 2)

    Pilnuje CLU Grentona. Kreator zbiera listę CLU, a plugin pisze z niej moduł:

        local LISTA = { { id = "CLU221000290", nazwa = "Parter" } }
        -- + silnik: co minutę get(0) (Uptime) z każdego CLU, po kolei

    Czas startu = teraz - Uptime. Zapisany trwale (persist), więc przetrwa reload i restart vCLU.
    Restart: nowy start przesunięty o więcej niż "tolerancja". Cisza: "cisza" nieudanych pytań z rzędu.
    Kafelek: VirtualSensor + expose (czas pracy w godzinach), do dodania w dowolnym dashboardzie.
    Powiadomienia idą przez Cloud.notify (aplikacja vclu), nie przez Telegram.
    Na podstawie tutoriala 19 z dokumentacji vCLU (Monitoring CLU).
]]

local VERSION = "0.3.3"

local plugin = Plugin:new("straznik-clu", {
    name = "Strażnik CLU",
    version = VERSION,
    description = "Watches Grenton CLUs: restarts and silence"
})
if type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/straznik-clu needs vclu 1.13 or newer", 0)
end

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end
local function q(s) return string.format("%q", tostring(s or "")) end
local function num(v, default, lo, hi)
    local n = tonumber(v)
    if n == nil then return default end
    if lo and n < lo then n = lo end
    if hi and n > hi then n = hi end
    return n
end

local ENGINE = [==[

local log = Logger:getShared()
local function info(t) log:info("[Strażnik CLU] " .. t) end
local function warn(t) log:warn("[Strażnik CLU] " .. t) end

local st = persist("straznik_clu", {})     -- id -> czas startu (unix), przeżywa reload i restart vCLU
local bledy = {}                           -- id -> nieudane pytania z rzędu (w pamięci)
local cisza = {}                           -- id -> true, gdy alarm "nie odpowiada" już poszedł
local AKTYWNE = {}                         -- CLU znalezione w rejestrze

-- Kafelek "czas pracy" (godziny) dla każdego CLU: w dashboardzie dodajesz go jak zwykły czujnik
local function kafelek(c)
    if not KAFELKI or not (VirtualSensor and expose) then return end
    local slug = c.id:lower():gsub("[^%w]+", "_")
    local ok, err = pcall(function()
        local o = VirtualSensor:new("straznik_" .. slug, { persist = false })
        expose(o, "number", { path = "straznik." .. slug, name = c.nazwa .. ": czas pracy",
            readonly = true, unit = "h", state_class = "measurement" })
        c._kafel = o
    end)
    if not ok then warn(c.nazwa .. ": kafelek: " .. tostring(err)) end
end

local function pokaz(c, up)
    if c._kafel and up then pcall(function() c._kafel:setValue(math.floor(up / 360 + 0.5) / 10) end) end
end

local function godzina(ts)
    return os.date("%H:%M:%S", ts)
end

local function zglos(tytul, tekst)
    info(tytul .. ": " .. tekst)
    if not POWIADOMIENIA then return end
    if not (Cloud and Cloud.notify) then return warn("brak Cloud.notify: sparuj vCLU z chmurą") end
    local _, err = Cloud.notify{ title = tytul, body = tekst, to = DO_KOGO }
    if err then warn("Cloud.notify: " .. tostring(err)) end
end

local function obiekt(id)
    local o = rawget(_G, id)
    if o ~= nil then return o end
    local ok, v = pcall(function() return _:get(id) end)
    if ok then return v end
    return nil
end

-- Uptime (cecha 0) w sekundach albo nil
local function uptime(wynik)
    local n = tonumber(wynik)
    if n and n >= 0 then return n end
    return nil
end

local function sprawdz(c, wynik)
    local up = uptime(wynik)
    if not up then return false end
    local teraz = os.time()
    local start = teraz - up
    pokaz(c, up)

    if bledy[c.id] and bledy[c.id] >= CISZA and cisza[c.id] then
        zglos("CLU wróciło: " .. c.nazwa, "odpowiada od " .. godzina(teraz))
    end
    bledy[c.id], cisza[c.id] = 0, nil

    local stary = tonumber(st[c.id])
    if stary and start - stary > TOLERANCJA then
        zglos("Restart CLU: " .. c.nazwa, "wystartowało o " .. godzina(start) .. " (poprzedni start " .. godzina(stary) .. ")")
    elseif stary == nil then
        info(c.nazwa .. ": pierwszy odczyt, start " .. godzina(start))
    end
    if stary == nil or math.abs(start - stary) > TOLERANCJA then st[c.id] = start end
    return true
end

local function porazka(c, powod)
    bledy[c.id] = (bledy[c.id] or 0) + 1
    warn(c.nazwa .. ": brak odpowiedzi (" .. bledy[c.id] .. "/" .. CISZA .. ") " .. tostring(powod or ""))
    if bledy[c.id] == CISZA then
        cisza[c.id] = true
        zglos("CLU nie odpowiada: " .. c.nazwa, "brak odpowiedzi od " .. CISZA .. " pytań z rzędu, ostatnio " .. godzina(os.time()))
    end
end

-- Jedno pytanie: get(0) na CLU. Bez blokowania, gdy vCLU ma executeAsync; inaczej zwykły execute.
local function pytaj(c, clu, gotowe)
    local zrobione = false
    local function koniec(wynik, err)
        if zrobione then return end
        zrobione = true
        if err ~= nil or wynik == nil then porazka(c, err)
        elseif not sprawdz(c, wynik) then porazka(c, "odpowiedź: " .. tostring(wynik)) end
        gotowe()
    end
    if clu.executeAsync then
        local ok, e = pcall(function() clu:executeAsync(0, "get(0)", koniec) end)
        if not ok then koniec(nil, e) end
    else
        local ok, w, err = pcall(function() return clu:execute(0, "get(0)") end)
        if ok then koniec(w, err) else koniec(nil, w) end
    end
end

-- Po kolei: następne CLU dopiero po odpowiedzi poprzedniego
local function runda()
    local i = 0
    local function dalej()
        i = i + 1
        local c = AKTYWNE[i]
        if not c then return end
        pytaj(c, c._clu, dalej)
    end
    dalej()
end

for _, c in ipairs(LISTA) do
    local clu = obiekt(c.id)
    if clu then
        c._clu = clu
        kafelek(c)
        AKTYWNE[#AKTYWNE + 1] = c
    else
        warn(c.nazwa .. ": nie ma obiektu " .. c.id .. " (Debug -> Registry)")
    end
end

if #AKTYWNE > 0 then
    setTimeout(runda, 30 * 1000)                       -- pierwsze pytanie po 30 s od startu
    setInterval(runda, CO_ILE_MS)
end

info("pilnuję CLU: " .. #AKTYWNE .. " z " .. #LISTA)

return {
    start = function(id) return st[id] end,            -- czas startu CLU (unix), np. dla dashboardu
}
]==]

-- Kreator: "Wykryj" pokazuje CLU z rejestru vCLU (globale CLU<numer>), zaznaczasz te do pilnowania.
local REG = _registry           -- w piaskownicy pluginu: tabela tylko do odczytu, klucze to ścieżki obiektów

-- Ścieżki obiektów z rejestru: najpierw list() (jeśli jest), potem przeglądanie tabeli _registry
local function paths()
    local out, why = {}, {}
    local reg = REG or _registry
    if reg == nil then return nil, "brak _registry w piaskownicy" end
    if type(reg) == "table" or type(reg) == "userdata" then
        local ok, fn = pcall(function() return reg.list end)
        if ok and type(fn) == "function" then
            local ok2, e = pcall(fn, reg)
            if ok2 and type(e) == "table" then
                for _, x in ipairs(e) do out[#out + 1] = type(x) == "table" and tostring(x.path or "") or tostring(x) end
            else why[#why + 1] = "list(): " .. tostring(e) end
        end
        if #out == 0 then
            local ok3, err = pcall(function() for k in pairs(reg) do out[#out + 1] = tostring(k) end end)
            if not ok3 then why[#why + 1] = "pairs: " .. tostring(err) end
        end
    else
        why[#why + 1] = "_registry to " .. type(reg)
    end
    if #out == 0 then return nil, table.concat(why, "; ") ~= "" and table.concat(why, "; ") or "rejestr jest pusty" end
    return out
end

local function foundClus()
    local all, why = paths()
    if not all then return nil, why end
    local seen, list = {}, {}
    for _, path in ipairs(all) do
        local clu = path:match("^(CLU%d+)[%.%-]")
        if clu and not seen[clu] then
            seen[clu] = true
            list[#list + 1] = { name = clu, id = clu, enabled = true }
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

plugin:discover(function(cfg, done)
    local list, why = foundClus()
    if list == nil then
        return done(nil, "Nie mogę odczytać rejestru vCLU (" .. tostring(why) .. "). Dodaj CLU ręcznie (numer z Debug → Registry)")
    end
    if #list == 0 then
        return done(nil, "W rejestrze nie ma żadnego CLU. Zaimportuj projekt z Object Managera (Integracje → Grenton → OM Files) albo dodaj CLU ręcznie")
    end
    done(list)
end)

plugin:onInit(function()
    plugin:log("info", "Strażnik CLU " .. VERSION)
end)

plugin:moduleCode(function(cfg, rows)
    cfg = cfg or {}
    rows = rows or cfg.devices or {}
    local out = {
        "-- Strażnik CLU (plugin @vonxavier/straznik-clu " .. VERSION .. "), wygenerowane przez kreator.",
        "-- Zmiany: Pluginy → Strażnik CLU → Konfiguruj. Ręczne poprawki znikną przy następnym zapisie kreatora.",
        "",
        "local CO_ILE_MS = " .. tostring(math.floor(num(cfg.interval, 60, 10, 3600) * 1000)),
        "local TOLERANCJA = " .. tostring(num(cfg.tolerance, 120, 10, 3600)),
        "local CISZA = " .. tostring(math.floor(num(cfg.silence, 3, 1, 20))),
        "local KAFELKI = " .. tostring(cfg.tiles ~= false),
        "local POWIADOMIENIA = " .. tostring(cfg.notify ~= false),
        "local DO_KOGO = " .. q(cfg.notifyAdmins == true and "admins" or "all"),
        "",
        "local LISTA = {",
    }
    local seen = {}
    for i, r in ipairs(rows) do
        if r.enabled ~= false then
            local id = trim(r.id):gsub("%s", "")
            local name = trim(r.name)
            if name == "" then name = id end
            if id == "" then
                out[#out + 1] = "-- pominięty wiersz " .. i .. ": brak numeru seryjnego"
                plugin:log("warn", "wiersz " .. i .. ": brak numeru seryjnego CLU")
            elseif seen[id] then
                out[#out + 1] = "-- pominięty wiersz " .. i .. ": " .. id .. " już jest na liście"
            else
                seen[id] = true
                out[#out + 1] = "    { id = " .. q(id) .. ", nazwa = " .. q(name) .. " },"
            end
        end
    end
    out[#out + 1] = "}"
    out[#out + 1] = ENGINE
    return table.concat(out, "\n")
end)

function plugin:getVersion()
    return VERSION
end

return plugin

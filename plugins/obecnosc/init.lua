-- @vonxavier/obecnosc (Plugin API 2)
-- Obecność domowników z aplikacji vclu (strefa GPS w telefonie, przez chmurę vclu).
-- Plugin w piaskownicy nie widzi chmury, więc kreator pisze moduł, który to robi:
-- czujnik 1/0 dla każdego domownika, "ktoś w domu" i sygnały dla Grentona.

local VERSION = "0.2.1"

local plugin = Plugin:new("obecnosc", {
  name = "Obecność domowników",
  version = VERSION
})

local TEMPLATE = [==[
-- Obecność domowników (@vonxavier/obecnosc @@VERSION@@), wygenerowane przez kreator.
local IMPULS_MS = 1000
local POWIADOM = @@NOTIFY@@
local SCIEZKI = {
    ktos      = @@OUT_ANYONE@@,      -- stan: ktoś jest w domu
    pierwszy  = @@OUT_FIRST@@,       -- impuls: pierwsza osoba wraca
    ostatni   = @@OUT_LAST@@,        -- impuls: ostatnia osoba wychodzi
}
local TYTUL = @@TITLE@@

local function log(level, text)
    Logger:getShared()[level](Logger:getShared(), "[Obecnosc] " .. text)
end

-- Od vCLU 1.17 powiadomienie ma nadawcę "obecnosc" (strona Powiadomienia: kanały i wyciszenie),
-- gdy idzie do wszystkich; do wybranych osób i na starszym vCLU idzie jak dotąd przez Cloud.notify
local function wyslijPowiadomienie(n)
    if Notify and Notify.new and (n.to == nil or n.to == "all") then
        local p = Notify.new(n.title):from("obecnosc"):body(n.body):priority(n.priority or "normal")
        if n.tag then p:tag(n.tag) end
        return p:send()
    end
    if not (Cloud and Cloud.notify) then return nil, "brak Cloud.notify" end
    return Cloud.notify(n)
end

if not Cloud or not Cloud.presence then
    log("warn", "brak Cloud.presence: zaktualizuj vCLU i sparuj go z chmurą (strona Chmura)")
    return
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

local outKtos, outPierwszy, outOstatni = obiekt("ktos"), obiekt("pierwszy"), obiekt("ostatni")

local function impuls(o)
    if o then o:switchOn(IMPULS_MS) end
end

local function slug(s)
    s = tostring(s or ""):lower()
    s = s:gsub("ą", "a"):gsub("ć", "c"):gsub("ę", "e"):gsub("ł", "l"):gsub("ń", "n")
         :gsub("ó", "o"):gsub("ś", "s"):gsub("ź", "z"):gsub("ż", "z")
    s = s:gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if s == "" then s = "osoba" end
    return s
end

local ktosCzujnik = VirtualSensor:new("obecnosc_ktos", { persist = false })
expose(ktosCzujnik, "occupancy", { id = "obecnosc_ktos", name = "Ktoś w domu" })

local osoby = {}       -- cloud:<id> -> VirtualSensor
local uzyteId = {}

local function czujnik(p)
    local s = osoby[p.user]
    if s then return s end
    local id = "obecnosc_" .. slug(p.name)
    if uzyteId[id] then id = id .. "_" .. tostring(p.user):gsub("%D", "") end
    uzyteId[id] = true
    s = VirtualSensor:new(id, { persist = false })
    expose(s, "occupancy", { id = id, name = p.name })
    osoby[p.user] = s
    log("info", "nowa osoba: " .. tostring(p.name))
    return s
end

local byloKtos = nil

-- Czujniki i wyjście "ktoś w domu" według aktualnej listy z chmury.
local function synchronizuj()
    for _, p in ipairs(Cloud.presence()) do
        czujnik(p):updateState(p.home and 1 or 0)
    end
    local ktos = Cloud.anyoneHome()
    ktosCzujnik:updateState(ktos and 1 or 0)
    if outKtos then outKtos:setValue(ktos and 1 or 0) end
    return ktos
end

byloKtos = synchronizuj()

Cloud.onPresence(function(e)
    local ktos = synchronizuj()
    if ktos and not byloKtos then impuls(outPierwszy) end
    if byloKtos and not ktos then impuls(outOstatni) end
    byloKtos = ktos
    log("info", tostring(e.name) .. (e.home and " w domu" or " poza domem"))
    if POWIADOM then
        wyslijPowiadomienie{ title = TYTUL, body = tostring(e.name) .. (e.home and " jest w domu" or " wyszedł z domu"), to = "all" }
    end
end)

-- Ktoś, kto dopiero włączył udostępnianie w aplikacji, nie wywołuje onPresence.
setInterval(function() byloKtos = synchronizuj() end, 60000)

log("info", "uruchomiono")
]==]

local function q(s) return string.format("%q", tostring(s or "")) end

plugin:moduleCode(function(cfg)
  cfg = cfg or {}
  local title = tostring(cfg.title or ""):match("^%s*(.-)%s*$")
  local map = {
    VERSION = VERSION,
    TITLE = q(title ~= "" and title or "Obecność"),
    NOTIFY = cfg.notify and "true" or "false",
    OUT_ANYONE = q(cfg.outAnyone),
    OUT_FIRST = q(cfg.outFirstHome),
    OUT_LAST = q(cfg.outLastLeft),
  }
  return (TEMPLATE:gsub("@@(%u[%u_]*)@@", function(k) return map[k] end))
end)

--- Wersja pluginu
function plugin:getVersion()
  return VERSION
end

return plugin

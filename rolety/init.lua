-- modules/rolety_slonce/init.lua
-- Zacienianie lamelami wg pozycji słońca (tylko lamele, roleta zostaje opuszczona).
-- Skala lameli (Grenton): 0 = otwarte (max światła), 90 = zamknięte.
--
-- WERSJA 1: DRY_RUN = true -> skrypt tylko loguje, co by zrobił.
-- Po sprawdzeniu logów ustaw DRY_RUN = false.

local log = Logger:getShared()

---------------------------------------------------------------------
-- KONFIGURACJA
---------------------------------------------------------------------
local CFG = {
    DRY_RUN          = true,
    LAT              = 50.00000,
    LON              = 20.00000,

    TICK_S           = 60,    -- jak często liczymy pozycję słońca (sekundy)
    MIN_RUCH_MIN     = 5,     -- min. odstęp między ruchami lameli jednej rolety
    KROK             = 5,     -- zmiana kąta mniejsza niż to nie powoduje ruchu
    PAUZA_RECZNA_MIN = 60,    -- pauza automatyki po ręcznej zmianie lameli

    LAMELA_SZEROKOSC = 70,    -- mm
    LAMELA_SKOK      = 60,    -- mm (rozstaw lameli; wartość domyślna, do potwierdzenia)
    MARGINES         = 5,     -- stopnie dodane "na zapas" do wyliczonego kąta

    KAT_OTWARTE      = 0,
    KAT_ZAMKNIETE    = 90,
}

-- azymut = kierunek, w który patrzy elewacja (stopnie od północy)
-- zakres = ile stopni od azymutu elewacji słońce jeszcze świeci w okno
-- min_elev = poniżej tej wysokości słońca nie zacieniamy
local ROLETY = {
    { nazwa = "Roleta_HS",      obj = "CLU221010939->ROL7366",      azymut = 170.02, zakres = 60, min_elev = 15 },
    { nazwa = "Roleta_Taras",   obj = "CLU221010939->ROL7367",   azymut = 274.85, zakres = 60, min_elev = 15 },
    { nazwa = "Roleta_Jadalnia", obj = "CLU221010939.ROL7369", azymut = 104.00, zakres = 60, min_elev = 15 },
    { nazwa = "Roleta_Gabinet", obj = "CLU221010939.ROL7243", azymut = 355.20, zakres = 60, min_elev = 15 },
}

---------------------------------------------------------------------
-- ADAPTERY DO API vCLU (jedyne miejsca do ewentualnej korekty)
---------------------------------------------------------------------

-- 1) Ustawienie kąta lameli. Metoda Grentona: SetLamelPosition.
local function ustaw_lamele(r, kat)
    r:setLamelPosition(kat)
end

-- 2) Odczyt aktualnego kąta lameli (do wykrycia ręcznej zmiany).
--    Zwraca liczbę albo nil, gdy odczyt się nie uda.
local function odczytaj_lamele(r)
    local ok, v = pcall(function() return r:get('LamelPosition') end)
    if ok and type(v) == 'number' then return v end
    return nil
end

-- 3) Cykliczne wywołanie funkcji co `sek` sekund.
--    DO DOPASOWANIA do API timerów vclu (docs.vclu.pl/docs/runtime/timers/).
local function co_sekund(sek, fn)
    Timer.every(sek, fn)
end

---------------------------------------------------------------------
-- KALENDARZ (tylko pozycja słońca)
---------------------------------------------------------------------
local kal = Calendar.new('rolety'):name('Rolety'):icon('sun')
    :location(CFG.LAT, CFG.LON)
    :build()

---------------------------------------------------------------------
-- MATEMATYKA
---------------------------------------------------------------------
local function roznica_azymutu(a, b)
    local d = (a - b + 180) % 360 - 180
    return d
end

-- Kąt zamknięcia lameli (0 = poziomo), przy którym lamele sąsiednie
-- zasłaniają się nawzajem dla danego kąta profilu słońca.
-- p      - kąt profilu słońca w płaszczyźnie prostopadłej do okna
-- warunek: szer * sin(theta + p) >= skok * cos(p)   ->   theta = asin(k) - p
local function kat_zacieniania(elev, d)
    local p = math.atan(math.tan(math.rad(elev)) / math.cos(math.rad(d)))
    local k = (CFG.LAMELA_SKOK / CFG.LAMELA_SZEROKOSC) * math.cos(p)
    if k > 1 then k = 1 end
    local theta = math.deg(math.asin(k) - p)
    if theta <= 0 then
        return CFG.KAT_OTWARTE            -- słońce wysoko, lamele poziomo już zasłaniają
    end
    theta = theta + CFG.MARGINES
    theta = math.ceil(theta / CFG.KROK) * CFG.KROK   -- zaokrąglenie w stronę większego zacienienia
    if theta > CFG.KAT_ZAMKNIETE then theta = CFG.KAT_ZAMKNIETE end
    return theta
end

-- Docelowy kąt dla jednej rolety i powód (do logu).
local function cel(r, az, elev)
    if elev <= 0 then
        return CFG.KAT_ZAMKNIETE, 'noc'
    end
    local d = roznica_azymutu(az, r.azymut)
    if math.abs(d) <= r.zakres and elev > r.min_elev then
        return kat_zacieniania(elev, d), string.format('słońce na elewacji (d=%.0f°)', d)
    end
    return CFG.KAT_OTWARTE, 'brak słońca na elewacji'
end

---------------------------------------------------------------------
-- STAN I PĘTLA GŁÓWNA
---------------------------------------------------------------------
local minuta = 0   -- licznik minut od startu (nie zależy od API zegara)
local stan = {}    -- nazwa -> { kat, minuta_ruchu, pauza_do }
local ostrzezono_odczyt = false

local function tick()
    minuta = minuta + CFG.TICK_S / 60

    local s = kal:sunPosition()
    local az = s.azimuth
    local elev = s.elevation or s.altitude
    if not az or not elev then
        log:warn('[ROLETY] brak pozycji słońca (az=%s, elev=%s)', tostring(az), tostring(elev))
        return
    end

    for _, r in ipairs(ROLETY) do
        local st = stan[r.nazwa]
        if not st then
            st = { kat = nil, minuta_ruchu = -1e9, pauza_do = -1 }
            stan[r.nazwa] = st
        end

        local obiekt = _:get(r.obj)
        local cel_kat, powod = cel(r, az, elev)

        -- ręczna zmiana: odczyt różni się od ostatniej komendy -> pauza
        if st.kat ~= nil and not CFG.DRY_RUN then
            local akt = odczytaj_lamele(obiekt)
            if akt == nil then
                if not ostrzezono_odczyt then
                    log:warn('[ROLETY] nie można odczytać LamelPosition - pauza po ręcznej zmianie nieaktywna')
                    ostrzezono_odczyt = true
                end
            elseif math.abs(akt - st.kat) > 3 and minuta >= st.minuta_ruchu + 1 then
                st.pauza_do = minuta + CFG.PAUZA_RECZNA_MIN
                st.kat = akt
                log:info('[ROLETY] %s: ręczna zmiana lameli (%s°), pauza %d min',
                    r.nazwa, tostring(akt), CFG.PAUZA_RECZNA_MIN)
            end
        end

        if minuta < st.pauza_do then
            -- pauza po ręcznej zmianie
        else
            local pierwszy = (st.kat == nil)
            local zmiana = pierwszy or math.abs(cel_kat - st.kat) >= CFG.KROK
            local odstep_ok = pierwszy or (minuta - st.minuta_ruchu) >= CFG.MIN_RUCH_MIN
            if zmiana and odstep_ok then
                log:info('[ROLETY] %s: lamele %s° -> %d° (%s; az=%.1f, wys=%.1f)%s',
                    r.nazwa, tostring(st.kat), cel_kat, powod, az, elev,
                    CFG.DRY_RUN and ' [DRY_RUN]' or '')
                if not CFG.DRY_RUN then
                    local ok, err = pcall(ustaw_lamele, obiekt, cel_kat)
                    if not ok then
                        log:error('[ROLETY] %s: błąd ustawienia lameli: %s', r.nazwa, tostring(err))
                    end
                end
                st.kat = cel_kat
                st.minuta_ruchu = minuta
            end
        end
    end
end

kal:on('ready', function()
    log:info('[ROLETY] start, DRY_RUN=%s', tostring(CFG.DRY_RUN))
    tick()
    co_sekund(CFG.TICK_S, tick)
end)

return kal

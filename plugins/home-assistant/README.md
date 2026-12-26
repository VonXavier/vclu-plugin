# Home Assistant

Wciąga encje z Home Assistanta do vCLU jednym kreatorem: wpisujesz adres i token, klikasz **Wykryj**, zaznaczasz
co wystawić w vCLU i (opcjonalnie) do którego obiektu Grenton to podpiąć. Jedno i drugie można łączyć.

Drugi kierunek, czyli obiekty Grenton pokazane w Home Assistancie, to osobny plugin
[Grenton](../grenton-ha/README.md).

Wymagania: vCLU 1.14 lub nowszy i Home Assistant dostępny z vCLU po HTTP (domyślnie port 8123).

> **Status:** odczyt i sterowanie sprawdzone na prawdziwym Home Assistancie (0.1.0). Zmiany na żywo przez WebSocket
> oraz zamki, odtwarzacze, odkurzacze i zawory (0.2.0) oraz wszystko z 0.3.0 (usługi, zdarzenia, filtry, listy zadań, kalendarz, kamery) są jeszcze nie sprawdzone. Jeśli coś nie działa,
> zajrzyj do **Debug → Logs**.

## Co obsługuje

| Domena w Home Assistancie | Jako co w vCLU |
|---|---|
| `light` | światło: wł./wył., jasność, temperatura barwowa i kolor, o ile je ma |
| `switch`, `input_boolean`, `automation` | przełącznik |
| `cover` | roleta, zasłona, brama: otwórz, zamknij, stop i pozycja 0-100% (0 zamknięta, 100 otwarta) |
| `fan` | wentylator z prędkością 0-100% (bez regulacji: wł./wył.) |
| `climate` | termostat: temperatura, wartość zadana, włączony lub wyłączony, tryb |
| `sensor` | liczba tylko do odczytu, z jednostką i klasą z Home Assistanta; tekst, gdy to nie liczba |
| `binary_sensor` | czujnik tak/nie, ruchu lub obecności (po klasie czujnika) |
| `person`, `device_tracker` | obecność: w domu = 1 |
| `input_number`, `number` | liczba z możliwością ustawienia |
| `select`, `input_select`, `input_text` | tekst (tylko odczyt); ustawisz go ze skryptu |
| `scene`, `script`, `button`, `input_button` | scena, czyli przycisk uruchamiający |
| `lock` | przełącznik: 1 zamknięty, 0 otwarty (zamknij i otwórz) |
| `media_player` | przełącznik wł./wył. oraz odtwarzanie, pauza, następny, poprzedni i głośność |
| `vacuum` | przełącznik: 1 sprząta (start), 0 wraca do bazy |
| `valve` | roleta: otwórz, zamknij, stop i pozycja 0-100% |
| `humidifier`, `siren` | przełącznik |
| `alarm_control_panel` | tekst z trybem alarmu (tylko odczyt) |
| `todo` | liczba otwartych pozycji listy (tylko odczyt); pozycje dodasz i odhaczysz ze skryptu |
| `calendar` | czujnik tak/nie: trwa wydarzenie; listę wydarzeń pobierzesz ze skryptu |
| `camera` | kamera do aplikacji vCLU: wtyczka rejestruje ją w module (`Camera.register`), a w Auto & Edit Dashboard dodajesz ją jako `id=Nazwa` |

**Zamki i alarmy trafiają do Grentona tylko w jedną stronę** (z Home Assistanta do obiektu), żeby skrypt Grentona
nie mógł ich przypadkiem otworzyć lub wyłączyć. Sterować zamkiem możesz z vCLU. Aktualizacje, pogoda i inne
domeny nie są obsługiwane.

## 1. Token w Home Assistancie

**Twój profil** (lewe menu, na dole) → **Bezpieczeństwo** → **Długoterminowe tokeny dostępu** → **Utwórz token**.
Skopiuj go od razu, Home Assistant pokaże go tylko raz. Token daje vCLU dostęp do całego Home Assistanta,
więc najlepiej utwórz osobny, np. o nazwie „vCLU”, który możesz w każdej chwili usunąć.

## 2. Instalacja

1. **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **Home Assistant**.
2. **Konfiguruj**, krok **Ustawienia**: wpisz adres (np. `http://192.168.1.20:8123`) i token, **zapisz**.
   Wtyczka musi być włączona. Gdy masz bardzo dużo encji, zawęź listę: **Tylko te domeny** (np. `light,switch,cover,climate`), **Tylko te pomieszczenia** (np. `Salon, Kuchnia`)
   albo **Tylko z tymi etykietami** (np. `vclu`: nadaj tę etykietę w Home Assistancie encjom lub urządzeniom, które chcesz mieć w vCLU; potrzebny Home Assistant 2024.4 lub nowszy).
3. Krok **Urządzenia**: kliknij **Wykryj**. Pojawią się encje z nazwami i pomieszczeniami z Home Assistanta.
   Przy każdej wybierz **Wystaw w vCLU jako** (albo **Nie wystawiaj**) i ewentualnie wpisz **Obiekt Grenton**.
4. Krok **Kod**: **Zapisz do modułu i przeładuj**.

Teksty i śledzone urządzenia są na liście, ale domyślnie nie wystawione. Baterie urządzeń, które podają ją jako atrybut, dostają osobny wiersz „… bateria” (też domyślnie niewystawiony). Encje `person` są wystawione jako obecność, więc mogą zasilać wtyczkę obecności domowników.

## Przypisanie do obiektów Grenton (opcjonalnie)

Wpisz ścieżkę obiektu CLU (np. `CLU221010939.DOU0001`), a wtyczka w kodzie modułu zsynchronizuje encję z tym obiektem
przez `bind`. Zmiana w Grentonie (Object Manager, skrypty) steruje encją, a zmiana encji trafia do obiektu.
Na starcie obiekt dostaje stan encji.

- Przełączniki, światła, wentylatory, rolety i liczby do ustawiania synchronizują się w obie strony.
- Czujniki (liczby, tak/nie, obecność) działają w jedną stronę: z Home Assistanta do obiektu Grenton.
- Sceny, termostaty i teksty nie są przypisywane.
- **Typ obiektu Grenton** mówi, jak przeliczyć wartość światła, wentylatora lub rolety. Domyślnie bez przeliczeń:
  światło to ułamek 0-1, wentylator i roleta 0-100% (0 zamknięta). Do wyboru: wł./wył. (0 lub 1), ściemniacz 0-1,
  procenty 0-100 i procenty odwrócone (np. dla rolety, która w Grentonie ma 0 otwarte).
- Wystawienie jest niezależne od przypisania: wybierz **Nie wystawiaj**, jeśli chcesz tylko przypisanie.
- Gdy obiektu o takiej ścieżce nie ma, moduł zapisze to w logu (`print`) i pominie przypisanie.

## Jak to działa

- **Zmiany na żywo:** wtyczka łączy się z WebSocketem Home Assistanta i dostaje zdarzenia `state_changed`, więc
  włącznik w ścianie zmienia obiekt w vCLU od razu. Gdy vCLU nie pozwala wysyłać przez WebSocket albo połączenie padnie,
  wtyczka łączy się ponownie, a w międzyczasie działa odczyt. Wyłączysz to w ustawieniach (**Natychmiastowe zmiany**).
- **Odczyt (zabezpieczenie):** co ustawiony czas (domyślnie 10 s) wtyczka czyta stan wszystkich encji jednym zapytaniem
  do `/api/states`. Przy działającym WebSockecie możesz go wydłużyć.
- Po poleceniu stan encji jest czytany od razu.
- **Sterowanie:** wtyczka wywołuje usługi Home Assistanta (`light.turn_on`, `cover.set_cover_position` i tak dalej).
- Pomieszczenia pobiera szablon `area_name()` Home Assistanta. Gdy się nie uda, lista jest bez pomieszczeń.
- Wtyczka działa lokalnie, bez chmury. Uprawnienie sieci domowej obejmuje porty 8123, 80 i 443; przy innym porcie
  zmień je na stronie wtyczek.
- Home Assistant za HTTPS z własnym certyfikatem lub przez zewnętrzny adres wymaga, żeby vCLU ufało certyfikatowi.

## Bez pętli i duplikatów (0.3.1)

- **Encje nie wracają do Home Assistanta.** Wszystko, co vCLU wystawia, wysyła też przez MQTT do Home Assistanta.
  Encja pobrana z Home Assistanta wracała więc jako kopia (`light.vclu_ha_…`). Moduł z kreatora wywołuje teraz
  `homekitOnly()` dla każdej encji: zostaje HomeKit, aplikacja vCLU i dashboardy, a MQTT nie. Gdyby kopia była
  potrzebna, włącz **Odsyłaj encje z powrotem do Home Assistanta (MQTT)** i zapisz kreator jeszcze raz.
- **Stare kopie** z wcześniejszych wersji mogą zostać w Home Assistancie, bo ich opis discovery leży na brokerze MQTT
  (wiadomości zachowane, retained). Usuń je w Home Assistancie albo wyślij pustą wiadomość retained na
  `homeassistant/<domena>/vclu_ha_<id>/config`.
- **Wykryj pomija obiekty vCLU.** Encje `*.vclu_*` to obiekty, które vCLU sam wysłał do Home Assistanta
  (Grenton, Tuya i inne). Wciągnięcie ich z powrotem zamknęłoby pętlę, a przypisanie do tego samego obiektu Grenton
  zrobiłoby krąg. Obiekty Grenton w Home Assistancie wystawia plugin [Grenton](../grenton-ha/README.md).
- **Temperatura i wilgotność** z czujnika Home Assistanta są wystawiane jako `temperature` i `humidity`, nie jako
  liczba: liczą się do temperatury pokoju, kafelków pokoi, Smart Panelu i HomeKit.
- **Przypisanie do Grentona nie robi pętli:** zmiana idzie tylko przy innej wartości, a `bind()` nie kopiuje z powrotem
  tego, co sam zapisał (także po zaokrągleniu jasności).

## Ręcznie, bez kreatora

```lua
local ha = Plugin.getPlugin("@vonxavier/home-assistant")

local lampa = ha:entity("light.salon")
expose(lampa, "light", { path = "ha.salon", name = "Salon", area = "Salon" })

local temp = ha:entity("sensor.salon_temperatura")
expose(temp, "number", { path = "ha.temp", name = "Temperatura", readonly = true,
    unit = "°C", device_class = "temperature", state_class = "measurement" })

-- encja z synchronizacją do obiektu Grenton
local g = _:get("CLU221010939.DOU0001")
bind(g, lampa, { initial = lampa })
```

Rodzaje (`kind`): `switch`, `light`, `number`, `setpoint`, `binary`, `text`, `cover`, `fan`, `climate`, `media`, `scene`.
Bez `kind` wynika z domeny (czujnik `sensor` to liczba, dla tekstu podaj `{ kind = "text" }`).
Każdy obiekt ma `getValue()`, `isOnline()` i `onChange(cb)`. Przełącznik ma ponadto `switchOn()`, `switchOff()`,
`toggle()` i `isOn()`. Światło dodaje `setBrightness(0-100)`, `setColorTemp(kelwiny)` i `setColor(r, g, b)`.
Roleta ma `open()`, `close()`, `stop()` i `setPosition(0-100)`. Wentylator ma `setSpeed(0-100)`, termostat
`setSetpoint(temperatura)`, `switchOn()`, `switchOff()` i `setMode("heat")`, odtwarzacz `play()`, `pause()`, `next()`, `previous()` i `setVolume(0-100)`, a scena `execute()`.

## Usługi, zdarzenia i dodatki w skryptach

```lua
local ha = Plugin.getPlugin("@vonxavier/home-assistant")

-- dowolna usługa Home Assistanta (też z akcji dla agentów i asystenta: "call", z potwierdzeniem)
ha:call("light.turn_on", { entity_id = "light.salon", brightness_pct = 30 })
ha:call("notify.mobile_app_telefon", { message = "Ktoś przy bramie" })

-- zdarzenia na szynie Home Assistanta (odbiór wymaga WebSocketu)
ha:onEvent("vclu_alarm", function(data) print(data.zone) end)
ha:fireEvent("vclu_alarm", { zone = "garaz" })

-- atrybut encji jako osobny obiekt: po "#"
local bateria = ha:entity("lock.drzwi#battery_level")
local wilg = ha:entity("climate.salon#current_humidity")

-- stan i atrybuty bez obiektu
local st = ha:entityState("light.salon")  -- { state = "on", attributes = { ... } } albo nil

-- lista zadań, kalendarz, kamera (zdjęcie do skryptu; w aplikacji vCLU kamera idzie przez kreator)
local zakupy = ha:entity("todo.zakupy")
zakupy:add("mleko"); zakupy:complete("mleko")
zakupy:items(function(lista, err) print(#lista) end)
ha:entity("calendar.rodzina"):events(7, function(lista) print(#lista) end)
ha:entity("camera.brama", { kind = "camera" }):snapshotBase64(function(b64) print(#b64) end)
```

Dodatkowe metody: termostat `getPreset()`, `presets()`, `setPreset(p)`, `setFanMode(m)`, `setSwingMode(m)`, `setHumidity(h)`;
światło `effects()` i `setEffect(nazwa)`; wentylator `setPreset(p)` i `oscillate(true)`; nawilżacz `setHumidity(h)` i `setMode(m)`.
Akcja `call` pozwala agentowi wywołać każdą usługę (także `lock.unlock`), dlatego vCLU prosi o potwierdzenie.

**Kamery w aplikacji vCLU:** w kreatorze wybierz przy kamerze **Kamera (do aplikacji vCLU)**. Moduł zarejestruje ją jako
`camera_nazwa` (id jest w kodzie modułu; dłuższe niż 32 znaki bez `camera_` na początku), a Home Assistant co jakiś czas zmienia token w adresie obrazu, więc wtyczka
rejestruje kamerę ponownie przy każdej zmianie. Obraz idzie po sieci domowej, przez chmurę vCLU kamery są domyślnie ukryte.

## Zmiany

- 0.3.3: kamery z długą nazwą encji trafiają do aplikacji vCLU. Id kamery może mieć najwyżej 32 znaki, a wtyczka
  tworzyła dłuższe i vCLU je odrzucał („Camera.register: id … is not…”). Krótsze id się nie zmieniają.
  Po aktualizacji zapisz kreator jeszcze raz.
- 0.3.2: moduł z kreatora wczytuje się także przy ponad 100 encjach. Wcześniej przekraczał limit 200 zmiennych
  lokalnych w Lua („too many local variables”) i nie powstawał żaden obiekt, a moduły kreatorów innych wtyczek,
  które są na liście po nim, też się nie wczytywały. Po aktualizacji zapisz kreator jeszcze raz. Każda encja jest
  teraz w osobnym bloku `do … end`, więc własny kod używający `e1`, `h1` itd. wpisz wewnątrz tego bloku.
- 0.3.1: encje z Home Assistanta nie wracają do niego przez MQTT jako kopie (`homekitOnly()`, ustawienie
  „Odsyłaj encje z powrotem…”); Wykryj pomija encje `*.vclu_*`; czujniki temperatury i wilgotności jako
  `temperature`/`humidity`.

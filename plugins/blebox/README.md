# BleBox plugin (vCLU) v1.0.1

Wymaga vCLU 1.17 lub nowszego (Plugin API 2, kreator urządzeń, powiadomienia). Na starszym vCLU zostań przy BleBox 0.6.0 (wymaga 1.14). Po aktualizacji z 0.3.0 wejdź w **Plugins → Installed** i jeśli karta pokazuje **czeka na zgodę**, kliknij **Zezwól** (dostęp do sieci domowej, port 80).

Fabryka obiektów dla urządzeń BleBox z API `switchBox` (switchBox, switchBoxD), `gateBox` (sterownik bramy) i `shutterBox` (rolety) i `dimmerBox` (ściemniacz); rolety i ściemniacz nieprzetestowane na sprzęcie po lokalnym HTTP. Bez chmury i bez zmiany firmware. Urządzenia dodajesz w kreatorze (od 0.6.0) albo ręcznie w kodzie przez `create()`, jak w `@vclu/tasmota-switch`. Dzięki temu możesz mieć dowolnie wiele urządzeń.

- znajduje urządzenie po **Identyfikatorze urządzenia** (z aplikacji BleBox), więc adres IP nie jest potrzebny, a zmiana adresu przez DHCP niczego nie psuje,
- jeden obiekt = jeden przekaźnik (switchBoxD ma dwa: `relay = 0` i `relay = 1`),
- **gateBox**: obiekt bramy z jedną akcją `trigger()` (impuls jak z pilota) i zabezpieczeniami przed przypadkowym otwarciem (patrz niżej),
- stan odświeża co 2 s, a zmiany z aplikacji BleBox trafiają do vclu,
- obiekt działa z `expose()` (HA, HomeKit) i można go połączyć z DOUT-em z Object Managera (most).

## Nowe w 1.0.1

- Pole kreatora **Brak odpowiedzi po (minuty)** jest teraz wymagane (wpisz np. `10`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Szybki start (kreator, od 0.6.0)

1. **Zainstaluj plugin** z repozytorium w panelu vclu i kliknij **Zezwól** na karcie (dostęp do sieci domowej, port 80).
2. **Pluginy → BleBox → Konfiguruj**. Podsieć jest odczytywana sama (vCLU 1.15+); wpisz ją tylko, gdy kreator nic nie znajdzie, i zapisz.
3. Kliknij **Wykryj**. Kreator znajdzie switchBox, switchBoxD (każdy przekaźnik osobno) i gateBox po Identyfikatorze urządzenia.
4. Przy każdej pozycji wpisz nazwę i pomieszczenie oraz wybierz, gdzie urządzenie ma być (patrz niżej: **tylko w vclu** albo **także w Grentonie**). Zapisz.
5. Kreator sam tworzy moduł z urządzeniami i mostem do DOUT. Nie kopiujesz żadnych plików.

Przekaźnik: DOUT działa jak zwykły przekaźnik, stan i komendy idą w obie strony (także z aplikacji BleBox i z Grentona). Pole **Wyłącz sam po** (vCLU 1.16+) wyłączy go po zadanym czasie.

Brama (gateBox): w OM ustaw dla jej DOUT sygnał 0,8 s. Każde włączenie DOUT to jeden impuls, wyłączenie nic nie robi. Zabezpieczenia pluginu (ignorowanie komend 10 s po starcie, odstęp 5 s, brak ponowień, odmowa przy offline) działają tak jak wcześniej. **Bramy nie wystawiasz domyślnie** do Home Assistanta i HomeKita (pole „Wystaw” jest dla niej wyłączone); po włączeniu otwiera się zdalnie przez chmurę vCLU dopiero po potwierdzeniu w aplikacji.

### Przejście z ręcznego mostu (0.5.0 i starsze)

Jeśli masz `modules/blebox-bridge.lua`, **nie zostawiaj go razem z kreatorem**: te same urządzenia byłyby tworzone dwa razy, a komendy z DOUT wysyłane podwójnie (plugin odrzuci drugi impuls bramy przez odstęp 5 s, ale nie warto na tym polegać). Najpierw dodaj urządzenia w kreatorze, potem usuń stary most (albo zakomentuj jego wiersze) i przeładuj Lua. Zamknij bramę i zabezpiecz psa na czas pierwszego testu.

## Ręcznie: kod w module (szybki start)

1. **Zainstaluj plugin** z repozytorium w panelu vclu. Konfiguracja nie jest potrzebna (`"config": {}`).
2. **Sprawdź Identyfikator urządzenia** w aplikacji BleBox (Szczegóły, aktualizacja i pomoc → *Identyfikator urządzenia*), np. `ee64c9c7496d`.
3. **Dodaj plik `modules/blebox-bridge.lua`**: skopiuj przykład `blebox-bridge.lua` z katalogu pluginu (`plugins/blebox/` w repozytorium), odkomentuj potrzebne wiersze i wpisz swoje urządzenia (nie używaj `user.lua`, bo to plik OM nadpisywany przy synchronizacji).
4. **Przeładuj Lua**. W logu pojawi się `Created: ...`, a po chwili `BleBox <id> online @ <adres>`.

Na vCLU 1.15+ plugin sam odczytuje podsieć domową. Na starszym, gdy Twoja sieć to nie `192.168.1.x`, dodaj w module `bb:setSubnet("192.168.0")` (adres jest potrzebny tylko do znalezienia urządzeń).

## Użycie

```lua
local bb = Plugin.getPlugin("@vonxavier/blebox")

-- jeden przekaźnik (switchBox) albo wybrany przekaźnik switchBoxD
local lampa = bb:create({ deviceId = "ee64c9c7496d", relay = 0, name = "Lampa" })

lampa:on()
lampa:off()
lampa:toggle()
lampa:on(function(ok, err) print(ok) end)   -- opcjonalny callback

if lampa:isOn() then print("włączona") end
lampa:onChange(function(new, old) print(old, "->", new) end)

expose(lampa, "switch", { name = "Lampa" })   -- HA / HomeKit
```

Przy pierwszym odczycie stanu po starcie `onChange` dostaje `old = nil`.

## Most do Object Managera (DOUT)

Plugin nie może sam zmieniać obiektów vclu (zabezpieczenie sandboxa), dlatego most jest w Twoim module. Przykład w `blebox-bridge.lua` (w katalogu pluginu):

```lua
bridge(lampa, "CLU221062464->DOU6243")
```

DOUT dodajesz w wizardzie vclu (moduł wirtualny, np. RELAY4) i synchronizujesz z OM. Id kopiujesz z OM, zapis ze strzałką działa. Zmiana DOUT w OM (lub w aplikacji) steruje BleBoxem, a zmiana w BleBoxie ustawia DOUT. Gdy komenda się nie powiedzie, DOUT wraca do prawdziwego stanu.

## Brama (gateBox)

`gateBox` to sterownik bramy lub drzwi, który wysyła **impuls** na wyjście bramy (jak pilot). Obiekt bramy nie ma stanu on/off, ma jedną akcję: `trigger()`.

```lua
local brama = bb:createGate({ deviceId = "aa48fafe697f", name = "Brama" })

brama:trigger()                                  -- jeden impuls (komenda "p")
brama:trigger(function(ok, err) print(ok, err) end)

brama:getPosition()   -- 0 zamknięta, 100 otwarta, 50 pośrednia lub nieznana
brama:isOnline()
brama:onChange(function(new, old) print(old, "->", new) end)
```

**Pozycja bramy:** gateBox zna ją tylko wtedy, gdy ma podłączone krańcówki do wejść IN1 i IN2. Bez nich zawsze zgłasza `50` (nieznana), więc nie traktuj tego jako stanu. Stan bramy możesz brać z osobnego czujnika (np. kontaktron w Zigbee2MQTT).

**Zabezpieczenia** (domyślnie włączone, bo błędny impuls otwiera lub zamyka bramę):

| Zabezpieczenie | Domyślnie | Działanie |
|---|---|---|
| uzbrajanie po starcie (`armDelay`) | 10 s | po utworzeniu obiektu komendy są ignorowane, więc przywrócenie stanu DOUT-a przy starcie vclu nie otworzy bramy |
| odstęp między impulsami (`cooldown`) | 5 s | podwójne kliknięcie nie wyśle drugiego impulsu |
| brak ponowień | zawsze | gdy komenda się nie powiedzie (timeout), nie wiadomo, czy impuls poszedł, więc plugin go nie powtarza. W logu pojawia się ostrzeżenie |
| odmowa przy offline | zawsze | gdy urządzenie nie odpowiada na odpytywanie, impuls nie jest wysyłany |
| jedna komenda naraz | zawsze | dopóki poprzednia trwa, kolejne są odrzucane |

Pominięta komenda jest zapisana w logu (`impuls pominiety (...)`), a `trigger()` zwraca `false` (callback dostaje `false` i powód).

### Most do DOUT dla bramy

W OM brama działa jak przycisk: DOUT z konfiguracją **Signal 0.8 s**. Most reaguje tylko na włączenie DOUT-a (0 → 1), a powrót do 0 po 0.8 s ignoruje, więc jedno naciśnięcie to jeden impuls. Stan do DOUT nie wraca (bramy nie ma jak odczytać).

```lua
local brama = bb:createGate({ deviceId = "aa48fafe697f", name = "Brama" })
bridgeGate(brama, "CLU221062464->DOU0144")
```

Pełny przykład z `bridgeGate()` jest w `blebox-bridge.lua` (w katalogu pluginu).

### Opcje `createGate()`

| Opcja | Domyślnie | Opis |
|---|---|---|
| `deviceId` | | Identyfikator urządzenia z aplikacji BleBox (zalecane) |
| `name` | `BleBox gate <id>` | nazwa wyświetlana |
| `id` | `blebox_gate_<deviceId>` | stały identyfikator dla `expose()` |
| `cooldown` | `5` | minimalny odstęp między impulsami (s) |
| `armDelay` | `10` | ile sekund po utworzeniu ignorować komendy |
| `pollInterval` | `5` | odpytywanie pozycji i dostępności (s) |
| `ip`, `subnet`, `polling` | | jak w `create()` |

`expose()` dla bramy wystawia ją na zewnątrz (HA, HomeKit): „włącz” wysyła impuls, „wyłącz” nic nie robi. Używaj tego świadomie, bo to otwieranie bramy spoza vclu.

## Opcje `create()`

| Opcja | Domyślnie | Opis |
|---|---|---|
| `deviceId` | | Identyfikator urządzenia z aplikacji BleBox (zalecane) |
| `relay` | `0` | numer przekaźnika |
| `name` | `BleBox <id> #<relay>` | nazwa wyświetlana |
| `id` | `blebox_<deviceId>_<relay>` | stały identyfikator dla `expose()` (po pierwszym `expose()` nie zmieniaj) |
| `ip` | | podpowiedź adresu. Bez `deviceId` urządzenie nie przetrwa zmiany IP |
| `subnet` | `192.168.1` | podsieć do wyszukiwania dla tego urządzenia |
| `polling` | `true` | odpytywanie stanu |
| `pollInterval` | `2` | interwał w sekundach |

Wymagane jest `deviceId` albo `ip`. `bb:create("ee64c9c7496d")` to skrót dla samego `deviceId`.

## API

Obiekt (jeden przekaźnik): `on([cb])`, `off([cb])`, `toggle([cb])`, `refresh()`, `isOn()`, `isOnline()`, `getValue()`, `getState()`, `getId()`, `getDeviceId()`, `getRelay()`, `onChange(cb)` (zwraca funkcję wyrejestrowującą), `setName()`, `setId()`, `setIp()`, `setPolling(enabled, interval)`. Oraz interfejs `expose()`: `get`, `set`, `switchOn`, `switchOff`, `on_event`.

Obiekt bramy: `trigger([cb])`, `getPosition()`, `isOnline()`, `getState()`, `getId()`, `getDeviceId()`, `refresh()`, `onChange(cb)`, `setName()`, `setId()`, `setIp()`, `setPolling(enabled, interval)`.

Plugin: `bb:create(opts)`, `bb:createGate(opts)`, `bb:setSubnet("192.168.0")`, `bb:scan([subnet])` (ręczny skan, wynik w logu), `bb:getDevices()`, `bb:getDiscovered()`.

## Jak to działa

- Skan podsieci (`GET /api/device/state` po adresach `.1`–`.254`) odpala się tylko wtedy, gdy urządzenie nie ma znanego adresu albo przestało odpowiadać (3 błędy z rzędu). Ostatni adres jest zapamiętany, więc zwykły start jest szybki. Gdy skan nie znajdzie urządzenia, kolejny rusza coraz później (30 s, 60 s, 2 min, 4 min, 8 min, potem co 10 min), żeby urządzenie, którego nie ma w sieci, nie skanowało jej bez przerwy. Po znalezieniu urządzenia albo ręcznym `bb:scan()` odstęp wraca do 30 s.
- Co 60 s plugin sprawdza, czy pod adresem nadal jest to samo urządzenie (po id), żeby nie sterować cudzym BleBoxem po zmianie adresu.
- Jedno urządzenie = jedno odpytywanie, niezależnie od liczby przekaźników.

## Sprawdzanie w logu

```
sudo journalctl -u vclu -f | grep -i blebox
```

| Objaw w logu | Przyczyna i rozwiązanie |
|---|---|
| `skipping @vonxavier/blebox: not configured` | Wpis pluginu w `.vclu.json` nie ma bloku `config`. Ta wersja ma `"config": {}` w `plugin.json`, więc po aktualizacji powinno przejść. Jeśli nie, dopisz do wpisu `"config": {}` przy zatrzymanym vclu. |
| `blebox-bridge: plugin @vonxavier/blebox niedostepny` | Plugin nie jest zainstalowany albo został pominięty (wiersz wyżej). |
| `Skan 192.168.1.x (...) zakonczony, znaleziono: 0` | Zła podsieć (`bb:setSubnet(...)`), albo vclu i BleBox są w różnych sieciach. |
| `Nie znaleziono BleBox <id> w 192.168.1.x, kolejny skan za ... s` | Urządzenia z tym `deviceId` nie ma w podsieci: sprawdź identyfikator w aplikacji BleBox i podsieć. Plugin szuka dalej, ale coraz rzadziej. |
| `@vonxavier/blebox wymaga vclu 1.13 lub nowszego` | Zaktualizuj vCLU albo zostań przy BleBox 0.3.0. |
| `nie znaleziono DOUT ...` | Nieprawidłowe id DOUT-a. Sprawdź w OM i czy moduł wirtualny jest w wizardzie i zsynchronizowany. |
| `Znaleziono BleBox <id> ...` | Skan znalazł urządzenie. Użyj tego id w `create({ deviceId = ... })` (przełączniki) albo `createGate({ deviceId = ... })` (gateBox). |

Nie znasz Identyfikatora? Wywołaj w module `bb:scan()` i zajrzyj do logu.

### Tylko w vclu albo także w Grentonie

Każde wykryte urządzenie możesz wystawić według własnego wyboru:

- **Tylko w vclu** (pole „Wystaw do Grentona” wyłączone, domyślnie): urządzenie działa w vclu, w panelach i w kodzie, a pole „Wystaw do Home Assistant i HomeKit” decyduje, czy widzą je HA i HomeKit. Grenton go nie widzi, więc nie zajmujesz DOUT-a.
- **Także w Grentonie** (pole włączone, wpisz **DOUT** z Registry, np. `CLU221062464->DOU6243`): Grenton widzi urządzenie jak zwykły przekaźnik (przekaźnik) albo przycisk (brama). Jeśli włączysz Grentona i nie wpiszesz DOUT, moduł zapisze ostrzeżenie w logu i urządzenie zostanie tylko w vclu.
- Dotyczy przekaźników (switchBox, switchBoxD) i bramy (gateBox). Rolety i ściemniacze są zawsze tylko w vclu (HA, HomeKit, panele, kod).
- Wpisy zapisane w kreatorze 0.9 i starszych działają jak dawniej: jeśli miały DOUT, zostają w Grentonie.

## Rolety (shutterBox, nieprzetestowane na sprzęcie)

**Rolety powstały bez sterownika shutterBox do testu**, na podstawie dokumentacji API BleBox, bibliotek BleBox używanych w integracji Home Assistant i atrapy urządzenia. Pierwszy test zrób przy rolecie, która może jechać bez ryzyka, i miej pod ręką przycisk na ścianie.

- Kreator wykrywa shutterBox (rodzaj `shutter`) i wystawia roletę jako `cover`. Rolety nie mają DOUT.
- Pozycja jak w vclu: **0 zamknięta … 100 otwarta** (BleBox liczy odwrotnie, plugin przelicza; -1 z urządzenia to „nieznana”, czyli `nil`). Jeśli pozycja bieżąca jest nieznana, plugin bierze zadaną, tak jak Home Assistant.
- W kodzie: `local r = bb:createShutter({ deviceId = "…", name = "Roleta" })`, potem `r:open()`, `r:close()`, `r:stop()`, `r:setPosition(40)`, `r:getPosition()`, `r:onChange(function(new, old) end)`, `r:isOnline()`.
- **Stan ruchu (od 0.9.0):** `r:getMovement()` zwraca `"down"`, `"up"`, `"stopped"`, `"closed"`, `"open"`, `"overload"`, `"motor_failure"` albo `"safety_stop"`; `r:isMoving()` mówi, czy jedzie. `getState()` pokazuje też surowy kod `state`.
- **Usterki (od 0.9.0):** przeciążenie, awaria silnika i zatrzymanie bezpieczeństwa (kody 5, 6, 8) dają wpis w logu i, gdy włączone są powiadomienia, jedno powiadomienie o wysokim priorytecie.
- **Kalibracja (od 0.9.0):** plugin raz odczytuje z urządzenia, czy roleta jest skalibrowana, i jaki ma tryb sterowania. `setPosition()` jest odrzucane bez zapytania do urządzenia, gdy roleta nie jest skalibrowana albo jej tryb nie obsługuje pozycji (bez kalibracji, zasłona, tylko uchyl). `r:isCalibrated()` pokazuje wynik.
- Zabezpieczenia: odmowa komendy, gdy urządzenie nie odpowiada; brak ponowień; `stop` zawsze idzie, nawet gdy inna komenda trwa.
- Uchył lamel (tilt) nie jest jeszcze obsługiwany.
- Powiadomienia o awariach (niżej) obejmują też rolety.

## Ściemniacz (dimmerBox, od 0.9.0, nieprzetestowany na sprzęcie)

- Kreator wykrywa dimmerBox (rodzaj `dimmer`) i wystawia go jako `dimmer`. Bez DOUT.
- W kodzie: `local d = bb:createDimmer({ deviceId = "…", name = "Lampa" })`, potem `d:setBrightness(40)` (0 do 100 %), `d:on()` (wraca do ostatniej jasności), `d:off()`, `d:toggle()`, `d:getBrightness()`, `d:getValue()` (0 do 1, jak w ściemniaczach vclu), `d:onChange(function(new, old) end)`.
- Urządzenie trzyma jasność 0 do 255; plugin przelicza. Bez ponowień, odmowa komendy przy offline, stan „nieznany” offline.
- Ściemniacze wLightBoxS i wLightBox (RGBW) są inne i nie są jeszcze obsługiwane.

## Hasło do urządzeń BleBox (od 0.9.0)

Jeśli w aplikacji BleBox włączyłeś hasło (uwierzytelnianie Basic), wpisz login i hasło w **Pluginy → BleBox → Konfiguruj**. Login jest zwykłym ustawieniem, hasło sekretem: nie trafia do kodu modułu ani do przeglądarki, a w logu jest zamaskowane. Ta sama para obowiązuje wszystkie urządzenia BleBox. Bez niej urządzenie z hasłem odpowiada 401, a w logu jest podpowiedź. Jeśli po zmianie ustawień urządzenie nadal odpowiada 401, przeładuj plugin.

## Brama: stop (od 0.9.0)

Jeśli drugie wyjście gateBox jest ustawione w urządzeniu jako **stop** (pole `extraButtonType` równe 1), obiekt bramy ma `gate:stop()` (komenda `GET /s/s`) i `gate:hasStop()`. W innych ustawieniach drugiego wyjścia (furtka, inna funkcja) `stop()` jest odrzucane z komunikatem w logu. Stop ma te same zabezpieczenia co impuls (uzbrajanie po starcie, brak ponowień, odmowa przy offline), ale nie czeka na odstęp między impulsami. W kreatorze brama dalej ma tylko impuls z DOUT.

## Powiadomienia o awariach (od 0.7.0)

W **Pluginy → BleBox → Konfiguruj** włącz **Powiadamiaj o awariach** (domyślnie wyłączone) i ustaw, po ilu minutach bez odpowiedzi ma pójść powiadomienie (domyślnie 10). Po aktualizacji kliknij **Zezwól** na nowe uprawnienie „powiadomienia”.

- BleBox przestaje odpowiadać (także gdy nie ma go w sieci od startu): jedno powiadomienie na awarię, a gdy wróci, drugie „znowu działa”.
- Brama: powiadomienie (priorytet wysoki), gdy impuls nie poszedł, bo urządzenie nie odpowiada, albo komenda się nie udała. Plugin nadal niczego nie ponawia.
- Nadawcą jest plugin; adresatów i wyciszenie ustawiasz na stronie **Powiadomienia** w panelu vCLU (domyślnie push do administratorów, przez chmurę vCLU). Platforma ogranicza je do 2 na minutę i 10 na godzinę.

## Stan „nieznany” (od 0.7.0)

Gdy BleBox nie odpowiada, obiekt wystawiony przez `expose()` zgłasza stan **nieznany**, a nie „wyłączony” (HA, HomeKit i panel pokażą go jako niedostępny). `getValue()` i `onChange()` zostają przy ostatnim znanym stanie, więc DOUT w Grentonie nie skacze przy chwilowej awarii WiFi. Do sprawdzenia w kodzie służy `isOnline()`.

## Nowe w 1.0.0

Pierwsza wersja stabilna: zbiera 0.6 do 0.9 w jedną całość.

- Kreator urządzeń z wyborem **tylko vclu** albo **także Grenton** dla każdego urządzenia.
- Przekaźniki (switchBox, switchBoxD) i brama (gateBox): sprawdzone na prawdziwych urządzeniach (przekaźniki z mostem do DOUT; impuls bramy sprawdzony tylko w testach z atrapą, nie na prawdziwej bramie).
- Rolety (shutterBox) i ściemniacz (dimmerBox): nieprzetestowane na sprzęcie, patrz sekcje wyżej.
- Powiadomienia o awariach, stan „nieznany” offline, login i hasło do urządzeń.
- Wymaga vCLU 1.17.

## Nowe w 0.9.0

Dane z integracji Home Assistant (`blebox` i biblioteka `blebox_uniapi`):

- **Rolety:** znane kody stanu, ruch i usterki, odczyt kalibracji i trybu sterowania, pozycja zadana jako zapas, powiadomienie o usterce.
- **dimmerBox:** `bb:createDimmer()`, kreator, `expose` jako `dimmer`. Nieprzetestowane na sprzęcie.
- **Hasło (Basic Auth):** login i sekret w ustawieniach kreatora.
- **Brama:** `stop()` gdy drugie wyjście jest ustawione jako stop.
- Przekaźniki i impuls bramy bez zmian.

## Nowe w 0.8.0

- Obsługa **shutterBox** (rolety): `bb:createShutter()`, obiekt z `open/close/stop/setPosition`, kreator i `expose()` jako `cover`. Nieprzetestowane na sprzęcie, patrz wyżej.
- Przekaźniki i brama bez zmian.

## Nowe w 0.7.0

- Powiadomienia o awariach (vCLU 1.17+), opcjonalne, patrz wyżej.
- Stan „nieznany” zamiast „wyłączony”, gdy urządzenie nie odpowiada (dotyczy `expose()`).
- Poprawka: podsieć wpisana w ustawieniach kreatora jest teraz używana także przez skanowanie w tle, a nie tylko przy „Wykryj”.
- Wymagane vCLU: 1.17.

## Nowe w 0.6.0

- **Kreator urządzeń** (`form.json`): wykrywanie BleBox w sieci, wybór DOUT dla każdego przekaźnika i bramy, generowany moduł z mostem. Wzorzec jak w pluginie Shelly.
- Most z kreatora używa zdarzeń DOUT (`EVENT_ON_SWITCH_ON/OFF`), jak Shelly, więc komendy z aplikacji Grentona przechodzą tą samą drogą co z OM (do sprawdzenia na Twojej instalacji).
- Brama w kreatorze: tylko narastające zbocze DOUT, domyślnie niewystawiona na zewnątrz, a po wystawieniu zdalnie wymaga potwierdzenia (vCLU 1.16+).
- Ręczny tryb (`create()`, `createGate()`, `blebox-bridge.lua`) działa bez zmian.
- Wymagane vCLU: 1.14 (kreator); podsieć automatycznie od 1.15, `maxOn` od 1.16.

## Nowe w 0.5.0

- vCLU 1.15+: podsieć do skanowania jest odczytywana z vCLU, więc `bb:setSubnet()` zwykle nie jest potrzebne.
- Limit czasu włączenia (vCLU 1.16+), w swoim module: `expose(lampa, "switch", { name = "Lampa" }):maxOn(1800)` wyłączy przekaźnik po 30 minutach, także włączony przyciskiem na ścianie.

## Zmiany w 0.4.1

- skan podsieci dla urządzenia, którego nie ma w sieci, rusza coraz rzadziej (do co 10 min) zamiast co 30 s bez końca; w logu jest ostrzeżenie z identyfikatorem,
- na vCLU 1.12 plugin od razu zgłasza, że wymaga 1.13 lub nowszego (1.12 nie czyta `requires`),
- `plugin.json` ma tagi; API obiektów i most bez zmian.

## Zmiany w 0.4.0

- Plugin API 2: `plugin.json` ma `"api": 2`, wymaga vCLU 1.13 lub nowszego i deklaruje uprawnienie `lan` (port 80),
- po aktualizacji z 0.3.0 plugin może czekać na zgodę: dopóki nie klikniesz **Zezwól** w **Plugins → Installed**, most w `modules/` nie dostanie pluginu (w logu `blebox-bridge: plugin @vonxavier/blebox niedostepny`), więc przełączniki i brama nie działają,
- kod i API obiektów bez zmian: `create()`, `createGate()` i most działają jak w 0.3.0,
- przykład `blebox-bridge.lua` ma urządzenia zakomentowane, z miejscem na Twoje identyfikatory.

## Zmiany w 0.3.0

- obsługa **gateBox**: `bb:createGate()` i obiekt bramy z `trigger()`,
- skan podsieci znajduje teraz też gateBox (`type: gateBox`), nie tylko switchBox,
- zabezpieczenia impulsu: uzbrajanie po starcie, odstęp między impulsami, brak ponowień, odmowa przy offline,
- `blebox-bridge.lua` (w katalogu pluginu) ma `bridgeGate()` (DOUT jako przycisk, tylko narastające zbocze),
- przełączniki działają jak w 0.2.0 (bez zmian w API).

## Zmiany względem 0.1.x

- plugin nie ma już własnej konfiguracji (`subnet`, `bindings`...): urządzenia konfiguruje się w kodzie przez `create()`,
- zniknęły obiekty `status`/`dev_*` i zdarzenie `blebox:changed`: zamiast nich jest `onChange()` na obiekcie,
- most w `modules/` trzeba zastąpić nową wersją z `blebox-bridge.lua` (w katalogu pluginu),
- blok `config` dopisany ręcznie w `.vclu.json` można zostawić (jest ignorowany).

## Ograniczenia

- Obsługiwane API: `switchBox`, `gateBox`, `shutterBox` i `dimmerBox` (dwa ostatnie nieprzetestowane na sprzęcie). Światła `wLightBoxS` i `wLightBox` (RGBW), pomiar mocy w switchBox i czujniki (temperatura, powietrze) to kolejne wersje.
- Brama: tylko komenda „primary” (impuls). Komendy otwórz/zamknij wymagają krańcówek (bez nich urządzenie zwraca błąd 409), więc nie są wystawione.
- Brama: pozycja (`getPosition()`) ma sens tylko z podłączonymi krańcówkami.
- Kreator nie dodaje nowych urządzeń samoczynnie: nowe dodajesz przez **Wykryj** albo w kodzie (`create()`). Hasło do urządzeń: jedna para loginu i hasła dla wszystkich.

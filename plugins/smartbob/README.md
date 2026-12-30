# Smartbob (@vonxavier/smartbob) 0.3.1

Sterowniki [Smartbob](https://smartbob.pl/) (ESP32 z firmware ESPHome) w vCLU, lokalnie (HTTP albo MQTT) i bez chmury, klikane w kreatorze bez pisania kodu: wyjścia (przekaźniki), światła ściemniane, rolety, wejścia i czujniki.

Wymagania: vCLU 1.14 lub nowszy i sterownik Smartbob z firmware ESPHome z szablonów producenta ([SmartbobAutomatyka-GIT](https://github.com/SmartbobAutomatyka/SmartbobAutomatyka-GIT), folder `ESPHOME`). Są dwa sposoby połączenia, możesz mieszać je w jednej instalacji:

- **HTTP** (adres IP): `web_server` na porcie 80, szablony go mają. Nic nie trzeba dopisywać.
- **MQTT** (`mqtt:prefiks`): szablony nie mają bloku `mqtt:`, więc dopisz go w ESPHome (broker, np. Mosquitto, ten sam co w vCLU). Domyślne `discovery` ma zostać włączone, bo z niego plugin bierze listę encji. Prefiks to `topic_prefix`, domyślnie nazwa urządzenia (np. `sm-lite-1616r`), jeden poziom bez `/`.

Sterownik musi być w tej samej sieci co vCLU.

> **Status:** sprawdzony na atrapach (strumień zdarzeń ESPHome oraz wiadomości MQTT discovery): wykrywanie, stany, komendy, kod modułu. Na prawdziwym sterowniku Smartbob jeszcze nie. Tematy MQTT są zapisane według domyślnych ustawień ESPHome, ale nie widziałem ich z prawdziwego urządzenia.

## Nowe w 0.3.1

- Pole kreatora **Prefiks discovery MQTT** jest teraz wymagane (wpisz np. `homeassistant`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**.
2. Wpisz sterowniki oddzielone przecinkami, opcjonalnie z nazwą po `=`: adres IP (HTTP) albo `mqtt:prefiks` (MQTT), np. `192.168.1.50=rozdzielnia, mqtt:sm-lite-1616r=garaz`. Zapisz.
3. **Wykryj**: plugin czyta wszystkie encje sterownika (około 5 s). Przez MQTT bierze je z wiadomości discovery, które ESPHome publikuje na `homeassistant/...` (retained).
4. Popraw nazwy i pomieszczenia, wybierz **Wystaw w vCLU jako** albo **Nie wystawiaj**, opcjonalnie wpisz **Obiekt Grenton**. Zapisz. Kreator pokaże moduł przed zapisem.

Smartbob dostaje stały adres IP w routerze (rezerwacja DHCP), bo plugin łączy się po adresie.

## Co wykrywa

| Z ESPHome | W vCLU | Grenton |
|---|---|---|
| `switch` (przekaźnik) | przełącznik 1/0 | w obie strony |
| `light` (ściemniacz, PWM) | światło 0-1 | w obie strony |
| `cover` (roleta) | roleta 0-100 (0 zamknięta, 100 otwarta) | w obie strony |
| `binary_sensor` (wejście) | czujnik tak/nie | do Grentona |
| `sensor` (temperatura PCB, DS18B20, ADC, SCT, liczniki RS-485) | temperatura lub liczba | do Grentona |
| `text_sensor` | tekst (tylko odczyt) | do Grentona |

Domyślnie nie wystawia się diagnostyki szablonu (czas pracy, IP, Wi-Fi, przełączniki „SIGNAL ... REACTION”). Gdy sterownik ma rolety, jego przekaźniki też nie są wystawiane, bo należą do rolet i ręczne włączenie obu kierunków naraz groziłoby silnikowi. Możesz to zmienić w kreatorze, robisz to świadomie.

## Jak to działa

**HTTP**

- **Stany na żywo:** plugin trzyma długie połączenie z `GET /events` (Server-Sent Events z ESPHome web_server). Sterownik przy połączeniu sam wysyła stan wszystkich encji, potem każdą zmianę. Brak danych przez 45 s to ponowne połączenie, z coraz dłuższą przerwą, gdy sterownika nie ma.
- **Komendy:** `POST /switch/<id>/turn_on`, `/light/<id>/turn_on?brightness=`, `/cover/<id>/open|close|stop|set?position=`. Gdy sterownik nie zna id, plugin próbuje jeszcze nazwy encji.
- Dla jednego sterownika jest jedno połączenie, niezależnie od liczby encji.

**MQTT**

- Lista encji i ich tematy (stan, komenda, pozycja rolety) pochodzą z discovery. Plugin bierze tylko encje, których tematy zaczynają się od Twojego prefiksu.
- Stany z tematów `.../state` (przekaźnik `ON`/`OFF`, roleta `OPEN`/`CLOSED` i pozycja 0-100, czujnik liczbą, światło JSON), dostępność z `<prefiks>/status`.
- Komendy do tematów `.../command`: `ON`/`OFF`, `OPEN`/`CLOSE`/`STOP`, pozycja rolety na `.../position/command`, światło JSON z `brightness`.

## Użycie w kodzie

```lua
local sb = Plugin.getPlugin("@vonxavier/smartbob")

local r = sb:entity("192.168.1.50", "switch-relay_01", { kind = "switch" })
r:switchOn(); r:switchOff(); r:toggle()
r:onChange(function(new, old) print(old, "->", new) end)

local rol = sb:entity("192.168.1.50", "cover-roleta_1", { kind = "cover" })
rol:open(); rol:close(); rol:stop(); rol:setPosition(40)

local dim = sb:entity("192.168.1.50", "light-dim_1", { kind = "light", brightness = true })
dim:setBrightness(60)

sb:command("192.168.1.50", "cover-roleta_1", "stop")   -- dowolna komenda ESPHome
```

Id encji (`switch-relay_01`) bierzesz z kreatora albo z kolumny „Encja ESPHome”. Rodzaje (`kind`): `number`, `binary`, `switch`, `light`, `cover`, `text`.

## Rozwiązywanie problemów

| Objaw w logu | Przyczyna i rozwiązanie |
|---|---|
| `Sterownik nie odpowiada na http://.../events` | Zły adres, inna sieć albo brak `web_server` w konfiguracji ESPHome. Sprawdź w przeglądarce `http://<adres>/`. |
| `/events zwraca HTTP 401` | `web_server` ma włączone logowanie (`auth`). Ta wersja go nie obsługuje, usuń `auth` z konfiguracji ESPHome. |
| MQTT: Wykryj nic nie znajduje | Sterownik nie ma bloku `mqtt:` albo broker jest inny niż w vCLU, albo `discovery` jest wyłączone, albo prefiks (`topic_prefix`) jest inny niż wpisany. Sprawdź w Mosquitto: `mosquitto_sub -t 'homeassistant/#' -v`. |
| `brak połączenia` | Sterownik wyłączony albo zmienił adres. Ustaw rezerwację DHCP. |
| `cisza w strumieniu` | Sieć zerwała połączenie, plugin łączy się sam. |
| komenda bez skutku, w logu `HTTP 404` | Inne id encji w Twojej wersji ESPHome. Uruchom **Wykryj** jeszcze raz i porównaj id. |

## Ograniczenia

- Tylko firmware ESPHome: przez HTTP z `web_server` na porcie 80 bez logowania, albo przez MQTT z blokiem `mqtt:`. Fabryczny firmware (stare buildy z MQTT), SUPLA, Loxone i Ampio to osobne wersje.
- MQTT: prefiks tematu bez `/`, światła bez schematu JSON działają tylko jako włącz/wyłącz.
- Nie ma obsługi nachylenia lameli (`tilt`), kolorów RGB ani termostatów, choć sterowniki Smartbob mają RS-485 i 1-Wire: te dane przychodzą jako zwykłe odczyty (`sensor`).
- Nowy sterownik dopisujesz w ustawieniach i klikasz **Wykryj**.

## Nowe w 0.3.0

- Pole kreatora „Wyłącz sam po (minuty)” dla wyjść i świateł (vCLU 1.16+). Działa też po włączeniu przyciskiem na ścianie.

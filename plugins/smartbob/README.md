# Smartbob (@vonxavier/smartbob) 0.1.0

Sterowniki [Smartbob](https://smartbob.pl/) (ESP32 z firmware ESPHome) w vCLU, lokalnie i bez chmury, klikane w kreatorze bez pisania kodu: wyjścia (przekaźniki), światła ściemniane, rolety, wejścia i czujniki.

Wymagania: vCLU 1.14 lub nowszy, sterownik Smartbob z firmware ESPHome z szablonów producenta ([SmartbobAutomatyka-GIT](https://github.com/SmartbobAutomatyka/SmartbobAutomatyka-GIT), folder `ESPHOME`) i włączonym `web_server` na porcie 80 (szablony go mają). Sterownik musi być w tej samej sieci co vCLU.

> **Status:** sprawdzony na atrapie strumienia zdarzeń ESPHome (wykrywanie, stany, komendy, kod modułu). Na prawdziwym sterowniku Smartbob jeszcze nie.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**.
2. Wpisz adresy IP sterowników, oddzielone przecinkami, opcjonalnie z nazwą po `=`, np. `192.168.1.50=rozdzielnia, 192.168.1.51=garaz`. Zapisz.
3. **Wykryj**: plugin łączy się ze sterownikiem i czyta wszystkie jego encje (około 5 s).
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

- **Stany na żywo:** plugin trzyma długie połączenie z `GET /events` (Server-Sent Events z ESPHome web_server). Sterownik przy połączeniu sam wysyła stan wszystkich encji, potem każdą zmianę. Brak danych przez 45 s to ponowne połączenie, z coraz dłuższą przerwą, gdy sterownika nie ma.
- **Komendy:** `POST /switch/<id>/turn_on`, `/light/<id>/turn_on?brightness=`, `/cover/<id>/open|close|stop|set?position=`. Gdy sterownik nie zna id, plugin próbuje jeszcze nazwy encji.
- Dla jednego sterownika jest jedno połączenie, niezależnie od liczby encji.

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
| `brak połączenia` | Sterownik wyłączony albo zmienił adres. Ustaw rezerwację DHCP. |
| `cisza w strumieniu` | Sieć zerwała połączenie, plugin łączy się sam. |
| komenda bez skutku, w logu `HTTP 404` | Inne id encji w Twojej wersji ESPHome. Uruchom **Wykryj** jeszcze raz i porównaj id. |

## Ograniczenia

- Tylko firmware ESPHome z włączonym `web_server` na porcie 80 i bez logowania. Fabryczny firmware z MQTT, SUPLA, Loxone i Ampio to osobne wersje (MQTT będzie pierwszy, jeśli będzie potrzebny).
- Nie ma obsługi nachylenia lameli (`tilt`), kolorów RGB ani termostatów, choć sterowniki Smartbob mają RS-485 i 1-Wire: te dane przychodzą jako zwykłe odczyty (`sensor`).
- Nowy sterownik dopisujesz w ustawieniach i klikasz **Wykryj**.

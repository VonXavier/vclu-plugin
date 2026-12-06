# Tuya

Łączy vCLU z urządzeniami Tuya i Smart Life przez chmurę Tuya. Logujesz się tak jak w Home Assistant:
wpisujesz User Code z aplikacji, skanujesz kod QR i urządzenia z Twojego konta pojawiają się w kreatorze.
**Nie potrzebujesz konta na iot.tuya.com** ani żadnych kluczy.

Wymagania: vCLU 1.14 lub nowsze, konto w aplikacji Smart Life lub Tuya Smart z dodanymi urządzeniami i dostęp
vCLU do internetu.

> **Status:** wersja wstępna. Sprawdzona na symulacji serwera Tuya (podpisy i szyfrowanie zgodne z oficjalnym SDK
> Tuya), jeszcze nie na prawdziwym koncie. Jeśli coś nie działa, zajrzyj do **Debug → Logs**.

## Co obsługuje

| Urządzenie | Jako co |
|---|---|
| Gniazdka, przekaźniki, włączniki (kody `switch`, `switch_1`, `switch_2`...) | przełącznik |
| Żarówki, taśmy LED i ściemniacze | światło z jasnością, temperaturą barwową (zimna i ciepła biel) i kolorem, o ile je mają |
| Czujniki ruchu, obecności, drzwi i okien, zalania, dymu, gazu, czadu i sabotażu | czujnik tak/nie (ruch, obecność lub binarny) |
| Termostaty, grzejniki, klimatyzatory | termostat: temperatura, wartość zadana, włączony lub wyłączony, tryb grzania lub chłodzenia |
| Wentylatory i oczyszczacze powietrza z regulowaną prędkością | wentylator z prędkością 0-100% (bez regulacji prędkości: przełącznik) |
| Nawilżacze | przełącznik, liczba z wilgotnością zadaną i tekst z trybem |
| Rolety, zasłony, żaluzje (kod `control`, z pozycją `percent_control`) | roleta: otwórz, zamknij, stop i pozycja 0-100% (0 zamknięta, 100 otwarta) |
| Czujniki temperatury i wilgotności, bateria, pomiar mocy, napięcia, prądu i energii | liczba tylko do odczytu |
| Ustawienia włącz/wyłącz: blokada dziecięca, blokada, wyciszenie, jonizator, UV, sterylizacja, podświetlenie, alarm, dźwięk przycisków, tryb nocny | przełącznik |
| Liczniki energii pobranej i oddanej (liczniki z sieci), alarm SOS | liczba tylko do odczytu, czujnik tak/nie |
| Czujniki jakości powietrza (PM2.5, PM10, CO2, CO, lotne związki organiczne, formaldehyd) i natężenia światła | liczba tylko do odczytu |
| Stan połączenia urządzenia z chmurą Tuya | czujnik tak/nie, domyślnie nie wystawiany (wybierz w kreatorze) |
| Sceny Tuya ("tap-to-run") | scena, czyli przycisk uruchamiający scenę z aplikacji |

Kamery, zamki, bramy garażowe i czujniki, których kodów wtyczka nie zna, **nie są jeszcze obsługiwane**.
Urządzenie wielokanałowe (np. czterokrotny przekaźnik) daje osobny wiersz na każdy kanał.

## Przypisanie do obiektów Grenton (opcjonalnie)

W kroku **Urządzenia** każdy wiersz ma pole **Obiekt Grenton (opcjonalnie)**. Wpisz ścieżkę obiektu CLU
(np. `CLU221010939.DOU0001`), a wtyczka w kodzie modułu zsynchronizuje urządzenie Tuya z tym obiektem przez `bind`.
Zmiana w Grentonie (Object Manager, skrypty) steruje urządzeniem Tuya, a zmiana na urządzeniu trafia do obiektu.
Na starcie obiekt dostaje stan urządzenia Tuya.

- Przełączniki, światła, wentylatory, nawilżacze (wilgotność zadana) i rolety synchronizują się w obie strony.
- Czujniki (liczby, tak/nie) i stan online działają w jedną stronę: z Tuya do obiektu Grenton.
- Sceny, termostaty i tryby (tekst) nie są przypisywane.
- **Typ obiektu Grenton** (pole obok) mówi, jak przeliczyć wartość światła, wentylatora lub rolety. Domyślnie bez przeliczeń:
  światło to ułamek 0-1, wentylator i roleta 0-100% (0 zamknięta). Do wyboru: wł./wył. (0 lub 1), ściemniacz 0-1,
  procenty 0-100 i procenty odwrócone (np. dla rolety, która w Grentonie ma 0 otwarte). Wł./wył. dla wentylatora
  i rolety daje po stronie Tuya pełną prędkość lub pełne otwarcie.
- **Wystawienie (expose) jest niezależne:** wiersz może być wystawiony, przypisany do Grentona albo jedno i drugie.
  Wybierz **Nie wystawiaj**, jeśli chcesz tylko przypisanie.
- Gdy obiektu o takiej ścieżce nie ma, moduł zapisze to w logu (`print`) i pominie przypisanie.

Na razie ścieżkę wpisujesz ręcznie. Lista rozwijana obiektów wymaga zmiany w kreatorze vCLU.

**Roleta:** Tuya liczy pozycję odwrotnie (0 to otwarta), więc wtyczka ją odwraca. Gdyby Twoja roleta działała na odwrót, dopisz w module `invert = false`.

**Tryby** wentylatora, nawilżacza i oczyszczacza (kody `mode`) vCLU nie ma jak wystawić jako listy wyboru, więc tryb jest
tekstem tylko do odczytu. Ustawisz go ze skryptu: `obiekt:setMode("sleep")` (lista trybów: `obiekt:modes()`).

**Termostat:** z vCLU, Home Assistant i HomeKit zmieniasz temperaturę zadaną. Włączenie i wyłączenie oraz tryb
są w skrypcie: `switchOn()`, `switchOff()`, `setTuyaMode("auto")`.

## 1. User Code

W aplikacji Smart Life (albo Tuya Smart): **Ja → ustawienia (koło zębate) → Konto i bezpieczeństwo → User Code**.
To kod z liter i cyfr, który tylko wskazuje Twoje konto. Samo nie daje do niego dostępu.

## 2. Instalacja i logowanie

1. **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **Tuya**.
   W oknie instalacji zobaczysz, z jakimi serwerami wtyczka się łączy: to serwery Tuya.
2. **Konfiguruj**, krok **Ustawienia**: wpisz User Code i **zapisz**. Wtyczka musi być włączona.
3. Kliknij **Zaloguj**. Pojawi się kod QR.
4. W aplikacji Smart Life: **Ja → ikona skanera** (prawy górny róg), zeskanuj kod i potwierdź. Kod QR ważny jest
   około 3 minut i wtyczka sama pokazuje nowy, a całe logowanie trwa do 5 minut.
   Najlepiej otwórz kreator na komputerze, a kod zeskanuj telefonem. Jeśli kreator otwierasz na tym samym telefonie,
   przeglądarka po przełączeniu do aplikacji może na chwilę stracić sieć i kreator pokaże **Failed to fetch**,
   a w aplikacji pojawi się **This QR code has already been used**. Kliknij wtedy **Zaloguj** jeszcze raz,
   nowy kod zadziała.
5. Krok **Urządzenia**: kliknij **Wykryj**. Wtyczka pobierze urządzenia z konta. Poprawisz nazwy i pomieszczenia
   i wybierzesz, które pozycje wystawić. Wiersze ze stanem połączenia („online”) są na końcu listy. Czujniki mają ustawione miejsca po przecinku (Tuya podaje temperaturę
   235 zamiast 23,5).
6. Krok **Kod**: **Zapisz do modułu i przeładuj**.

**Kilka domów w Smart Life?** Wpisz w ustawieniach **Dom** nazwę lub id (kilka oddziel przecinkiem), a wtyczka
będzie widzieć urządzenia i sceny tylko z tych domów. Puste pole to wszystkie domy konta.

Wtyczka zapisuje tokeny sesji w sekretach i odnawia je sama. Hasła do konta Tuya nigdy nie widzi.

## Jak to działa

- **Sterowanie:** polecenie idzie przez chmurę Tuya, zwykle w ułamku sekundy do kilku sekund.
- **Zmiany stanu:** Tuya wysyła je od razu przez MQTT (szyfrowane połączenie z serwerem Tuya), więc wyłącznik
  w ścianie albo aplikacja zmieniają obiekt w vCLU natychmiast.
- **Zabezpieczenie:** co ustawiony czas (domyślnie 60 s) wtyczka czyta stan wszystkich urządzeń z konta jednym zapytaniem
  na dom. Odczyt działa też wtedy, gdy MQTT chwilowo się rozłączy; wtyczka łączy się wtedy ponownie.

## Dobre do wiedzenia

- To rozwiązanie **chmurowe**: gdy padnie internet albo Tuya, urządzenia nie odpowiedzą. Obiekty zachowają ostatni stan.
- Logowanie korzysta z tego samego mechanizmu co oficjalna integracja Tuya w Home Assistant, więc aplikacja może
  pokazać nazwę Home Assistant przy zatwierdzaniu. Wtyczka podpisuje i szyfruje zapytania tak jak oficjalne SDK Tuya.
- Jeśli aplikacja Smart Life po jakimś czasie wyloguje to połączenie, wtyczka napisze w logu, żeby zalogować się ponownie
  (**Konfiguruj → Zaloguj**).
- Sterowanie lokalne (bez chmury) nie jest zaimplementowane.

## Ręcznie, bez kreatora

```lua
local tuya = Plugin.getPlugin("@vonxavier/tuya")

local lampa = tuya:entity("ID_URZĄDZENIA", "switch_1")
expose(lampa, "switch", { path = "tuya.lampa", name = "Lampa", area = "Salon" })

-- scale = 1: Tuya podaje 235, a to 23,5
local temp = tuya:entity("ID_URZĄDZENIA", "va_temperature", { scale = 1 })
expose(temp, "number", { path = "tuya.temp", name = "Temperatura", readonly = true,
    unit = "°C", device_class = "temperature", state_class = "measurement" })

-- żarówka z jasnością, bielą i kolorem: kody funkcji z kreatora
local zarowka = tuya:entity("ID_URZĄDZENIA", "switch_led", { kind = "light",
    bright = "bright_value_v2", temp = "temp_value_v2", color = "colour_data_v2", mode = "work_mode" })
expose(zarowka, "light", { path = "tuya.zarowka", name = "Żarówka" })
```

Rodzaje (`kind`): `switch`, `number`, `setpoint`, `binary`, `online`, `enum`, `light`, `climate`, `fan`, `cover`, `scene`.
Każdy obiekt ma `getValue()`, `isOnline()` i `onChange(cb)`. Przełącznik ma ponadto `switchOn()`, `switchOff()`,
`toggle()` i `isOn()`. Światło dodaje `setBrightness(0-100)`, `setColorTemp(kelwiny)` i `setColor(r, g, b)`.
Roleta ma `open()`, `close()`, `stop()` i `setPosition(0-100)`. Wentylator ma `setSpeed(0-100)`, termostat `setSetpoint(temperatura)`, a scena `execute()`.
Identyfikatory urządzeń i kody funkcji zobaczysz w kroku z urządzeniami kreatora.

## Zgłaszanie problemów

Żeby błąd dało się szybko naprawić, dołącz do zgłoszenia:

- **Wersję wtyczki** z nagłówka kreatora (np. v0.6.0).
- **Urządzenie:** nazwę, kategorię i kody funkcji z kroku **Urządzenia**. Przy kamerach, zamkach i bramach garażowych
  to kody są najważniejsze, bo wtyczka jeszcze ich nie obsługuje.
- **Log:** w `/debug` ustaw poziom debug dla wtyczki Tuya, powtórz problem i wklej linijki ze strzałkami:
  `<-` to polecenie wysłane do urządzenia, a `-> push` to odpowiedź Tuya (kod i wartość).
- **Opis:** co zrobiłeś, co się stało i co powinno się stać (np. kolor ustawiony w aplikacji nie zgadza się z vCLU).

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
| Żarówki i taśmy LED (kod `switch_led`) | światło, tylko włącz i wyłącz |
| Czujniki temperatury i wilgotności, bateria | liczba tylko do odczytu |
| Pomiar mocy, napięcia, prądu i energii gniazdek | liczba tylko do odczytu |

Jasność i kolor światła, rolety, klimatyzacja, kamery i czujniki ruchu czy drzwi **nie są jeszcze obsługiwane**.
Urządzenie wielokanałowe (np. czterokrotny przekaźnik) daje osobny wiersz na każdy kanał.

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
5. Krok **Urządzenia**: kliknij **Wykryj**. Wtyczka pobierze urządzenia z konta. Poprawisz nazwy i pomieszczenia
   i wybierzesz, które pozycje wystawić. Czujniki mają ustawione miejsca po przecinku (Tuya podaje temperaturę
   235 zamiast 23,5).
6. Krok **Kod**: **Zapisz do modułu i przeładuj**.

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
```

Obiekt przełącznika ma `switchOn()`, `switchOff()`, `toggle()`, `isOn()`, `getValue()` (1 albo 0), `isOnline()` i
`onChange(cb)`. Identyfikator urządzenia i kod funkcji zobaczysz w kroku z urządzeniami kreatora.

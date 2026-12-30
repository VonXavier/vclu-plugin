# Rotenso (vCLU)

Wtyczka do vCLU, która łączy **klimatyzatory Rotenso** z Wi-Fi (aplikacja **NetHome Plus**) z Grentonem i resztą domu.
Rotenso używa modułu Wi-Fi z protokołem **Midea**, więc wtyczka działa też z innymi markami na tym samym module (np. Midea, Comfee, Carrier, Inventor, Klimaire, Toshiba i inne sprzedawane z aplikacją NetHome Plus lub SmartHome).
Sterowanie jest **lokalne** (TCP w Twojej sieci). Klimatyzatory dodajesz **w kreatorze**, bez pisania kodu.

Co dostajesz:
- kreator sam **znajduje klimatyzatory w sieci**,
- włączanie i wyłączanie z Grentona przez wirtualny **DOUT** w vCLU (w Object Managerze wygląda jak zwykły przekaźnik),
- **termostat** w Home Assistancie i HomeKit: temperatura w pokoju, temperatura zadana (co 0,5 °C), tryb,
- **tryby jako przełączniki** (auto, chłodzenie, osuszanie, wentylator, grzanie),
- w skryptach: tryb, wentylator, nawiew, eco, turbo, sen, wyświetlacz i temperatura na zewnątrz (jeśli klimatyzator ją podaje).

> **Status:** wersja wstępna 0.2.1. Szyfrowanie i ramki sprawdzone na prawdziwych przykładowych ramkach z biblioteki referencyjnej i na symulatorze,
> **jeszcze nie na prawdziwym klimatyzatorze Rotenso**. Jeśli coś nie działa, zajrzyj do **Debug → Logs** i daj znać, co tam widać.

Wersja 0.2.1 (Plugin API 2, vCLU 1.14 lub nowsze).

---

## Nowe w 0.2.1

- Pole kreatora **Odczyt stanu co** jest teraz wymagane (wpisz np. `10`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Czego potrzebujesz

- [ ] vCLU w wersji **1.14 lub nowszej**
- [ ] vCLU w **tej samej sieci** co klimatyzator (ta sama podsieć). Rozgłoszenie, którym kreator szuka klimatyzatorów, nie przechodzi przez inne podsieci ani przez VPN
- [ ] Klimatyzator z modułem Wi-Fi **NetHome Plus**, podłączony do Wi-Fi (jednorazowo przez aplikację NetHome Plus)
- [ ] Wolny **DOUT** w vCLU (tryb *CLU with I/O*), jeśli chcesz włączać i wyłączać klimatyzator z Grentona

> **Aplikacja Rotenso SmartLife (Tuya)** to inny system. Takie klimatyzatory obsługuje wtyczka **Tuya**, nie ta.

---

## Krok 1. Przygotuj klimatyzator

1. Podłącz klimatyzator do domowego Wi-Fi przez aplikację **NetHome Plus**. Potem aplikacja nie jest już potrzebna.
2. Zalecane: w routerze nadaj klimatyzatorowi **stały adres IP**. Wtyczka poradzi sobie i bez tego (znajduje klimatyzator po numerze urządzenia), ale stały adres przyspiesza powrót po restarcie routera.

---

## Krok 2. Zainstaluj wtyczkę w vCLU

1. W panelu vCLU wejdź w **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin` i zainstaluj **Rotenso**.
2. Wtyczka poprosi o uprawnienia: **UDP** (porty 6445 i 20086, rozgłoszenie do szukania klimatyzatorów), **TCP** (port 6444, sterowanie) i **internet** do jednego serwera, `mapp.appsmb.com` (tylko dla szyfrowania V3, patrz niżej). Zatwierdź je na stronie **Plugins**. Od 0.2.0 także `lan`: tylko do odczytania adresu podsieci domowej.

> Wtyczka z kreatorem **nie uruchomi się, dopóki jej nie skonfigurujesz**. To normalne, przejdź do kroku 3.

---

## Krok 3. Dodaj klimatyzatory w kreatorze

Otwórz **Plugins → Rotenso → Konfiguruj**.

### 3.1. Ustawienia

| Pole | Co wpisać |
|---|---|
| **Odczyt stanu co** | Co ile sekund vCLU pyta klimatyzator o stan. Domyślnie 10 s |
| **Klimatyzator testowy (symulator)** | Do wypróbowania wtyczki bez prawdziwego klimatyzatora (patrz niżej) |
| **Podsieć do skanowania (opcjonalnie)** | Zostaw puste. Wpisz (np. `192.168.1`) tylko wtedy, gdy kreator niczego nie znajdzie, mimo że klimatyzator jest w tej samej sieci |
| **Region chmury NetHome Plus** | Tylko dla V3. Domyślnie DE |
| **Własne konto NetHome Plus** i **hasło** | Opcjonalnie, tylko dla V3 (patrz niżej) |
| **Ręczne klucze V3** | Opcjonalnie. Format `id=token:klucz; id2=token:klucz` |

Zapisz ustawienia.

### 3.2. Wykryj klimatyzatory

Kliknij **Wykryj**. Po kilku sekundach pojawi się lista: numer urządzenia, model, adres IP, wersja protokołu (V2 albo V3) i status.

**V2** (starsze moduły) nie wymaga żadnych kluczy.

**V3** (nowsze moduły) szyfruje rozmowę kluczem, który wydaje chmura NetHome Plus. Wtyczka pobiera go **raz** i zapamiętuje, potem steruje już tylko lokalnie. Pobranie odbywa się przez konto:
- domyślnie przez **wspólne konto z publicznej biblioteki Midea** (osobne dla regionów DE, KR i US), używane wyłącznie do pobrania klucza,
- albo przez **Twoje własne konto** NetHome Plus: wpisz e-mail i hasło w ustawieniach. Jeśli nie chcesz polegać na wspólnym koncie, zrób tak,
- albo bez chmury, jeśli masz klucze z innego źródła: wpisz je w **Ręczne klucze V3**.

Nic nie znaleziono? Sprawdź po kolei:
1. czy klimatyzator jest pod prądem i w Wi-Fi (czy działa w aplikacji NetHome Plus),
2. czy vCLU i klimatyzator są w tej samej sieci (bez VPN, bez osobnej sieci dla gości lub IoT),
3. czy zatwierdziłeś uprawnienia na stronie **Plugins** (krok 2),
4. czy router nie blokuje komunikacji między urządzeniami Wi-Fi (*AP isolation*),
5. wpisz podsieć w ustawieniach, zapisz i kliknij **Wykryj** jeszcze raz.

### 3.3. Uzupełnij wiersze

| Pole | Co wpisać |
|---|---|
| **Nazwa** | Jak ma się nazywać w Home Assistancie i HomeKit, np. `Klimatyzacja salon` |
| **Pomieszczenie** | Opcjonalnie |
| **DOUT w vCLU (dla Grentona)** | Opcjonalnie. ID **wolnego DOUT** z **Registry**, np. `CLU.DOU5048`. Grenton zobaczy go jak zwykły przekaźnik |
| **Tryby jako przełączniki** | Zostaw włączone: pięć przełączników (auto, chłodzenie, osuszanie, wentylator, grzanie) |
| **Dodatkowe funkcje** | Opcjonalnie: bieg wentylatora, nawiew, wyświetlacz, turbo, sen, eco jako osobne obiekty |
| **Wystaw do Home Assistant i HomeKit** | Zostaw włączone, jeśli ich używasz |

Zapisz. Wtyczka sama wygeneruje moduł z kodem i uruchomi się.

### Wypróbuj bez klimatyzatora (symulator)

Włącz w ustawieniach **Klimatyzator testowy (symulator)**, zapisz i kliknij **Wykryj**: na liście pojawi się fikcyjny klimatyzator, który odpowiada jak prawdziwy. Nie używa sieci. Żeby wrócić do prawdziwych urządzeń, wyłącz symulator, zapisz, usuń jego wiersz i kliknij **Wykryj**.

---

## Krok 4. Włączanie z Grentona (DOUT)

DOUT to „przekaźnik”, który istnieje tylko w vCLU. Włączenie go **włącza klimatyzator**, wyłączenie wyłącza. Zmiana pilotem lub w aplikacji przestawia DOUT po najwyżej tylu sekundach, ile ustawiłeś w „Odczyt stanu co”. Jeśli polecenie nie dotrze do klimatyzatora, DOUT wraca do prawdziwego stanu.

DOUT włącza klimatyzator w ostatnim trybie i z ostatnią temperaturą zadaną.

---

## Krok 5. Skrypty (opcjonalnie)

```lua
local rt = Plugin.getPlugin("@vonxavier/rotenso")
local klima = rt:create({ deviceId = "147334558165565", name = "Salon" })

klima:on()
klima:off()
klima:setMode("cool")        -- auto, cool, dry, fan_only, heat (włącza klimatyzator)
klima:setSetpoint(23.5)      -- 16 do 30, co 0,5
klima:setFan("auto")         -- auto, silent, low, medium, high, full, 0 do 5 albo 6 do 100 (%)
klima:setPreset("eco")       -- none, eco, boost (turbo), sleep, away (freeze)
klima:setSwing("vertical")   -- off, vertical, horizontal, both
klima:setDisplay(false)      -- światło wyświetlacza (przełącza, nie wszystkie modele)

print(klima:getTemperature(), klima:getSetpoint(), klima:isOn(), klima:getHvacMode())

klima:onChange(function(temp, old) end)
klima:onPower(function(new, old) end)
```

Każde polecenie przyjmuje opcjonalny ostatni argument `cb(ok)`.

---

## Jak to działa

- Klimatyzator odpowiada na rozgłoszenie **UDP** (porty 6445 i 20086) swoim numerem urządzenia, nazwą i adresem IP.
- Rozmowa idzie po **TCP, porcie 6444**. W wersji V2 ramki są szyfrowane AES-128 stałym kluczem, w V3 dodatkowo następuje uzgodnienie sesji z kluczem z chmury (AES-256).
- Wtyczka co kilka sekund pyta o stan i wysyła polecenia. Gdy klimatyzator przestaje odpowiadać, uznaje go za offline i szuka po numerze urządzenia, więc zmiana adresu IP nie przeszkadza.
- Klimatyzator można równolegle sterować pilotem i aplikacją.

---

## Ograniczenia

- **Nie sprawdzone na prawdziwym klimatyzatorze Rotenso**, tylko na ramkach z biblioteki referencyjnej i na symulatorze.
- Szyfrowanie V3 wymaga w vCLU obsługi AES-256-CBC. Jeśli jej nie ma, V3 nie zadziała, a w logach pojawi się komunikat; V2 działa niezależnie.
- Domyślne konto do pobrania klucza V3 jest **wspólne i publiczne** (z biblioteki open source). Może przestać działać bez uprzedzenia. Własne konto jest pewniejsze.
- Zakres temperatury stały: 16 do 30 °C. Wtyczka nie pyta klimatyzatora o jego możliwości, więc pokazuje wszystkie tryby.
- Modele **Rotenso SmartLife (Tuya)** nie są obsługiwane, użyj wtyczki Tuya.
- Klucze V3 leżą w pamięci wtyczki w vCLU (ukryte w logach i w panelu).

---

## Problemy

| Objaw | Co zrobić |
|---|---|
| Kreator nic nie znajduje | Lista kroków w 3.2, w szczególności ta sama sieć i brak izolacji klientów |
| V3: w statusie komunikat o chmurze lub tokenie | Sprawdź region i konto w ustawieniach albo wpisz własne konto lub klucze ręcznie |
| V3: „nie da się odszyfrować odpowiedzi (AES-256-CBC)” | Ta wersja vCLU nie obsługuje AES-256-CBC, V3 nie zadziała (V2 tak) |
| `offline` w logach | Klimatyzator bez prądu lub ze słabym Wi-Fi. Po powrocie wtyczka sama go znajdzie |
| Polecenie nie dociera | Klimatyzator mógł odrzucić wartość. Sprawdź, czy działa pilotem |

## Nowe w 0.2.0

- vCLU 1.15+: kreator sam odczytuje podsieć domową, gdy pole podsieci jest puste. Wtyczka prosi w tym celu o nowe uprawnienie `lan` (trzeba je zatwierdzić na stronie Plugins).
- Własny kafel klimatyzacji do dashboardu (temperatura, nastawa, włącznik). W module: `section:widget("rotenso.klimat", "salon", "Salon", { id = "<numer urządzenia>" })`. Bez `id` pokazuje pierwsze urządzenie.

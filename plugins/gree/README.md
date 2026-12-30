# Gree (vCLU)

Wtyczka do vCLU, która łączy **klimatyzatory Gree** (oraz marki na tym samym module Wi-Fi, np. Cooper&Hunter, Sinclair, EWT, Funai, Kaisai) z Grentonem i resztą domu.
Działa lokalnie w Twojej sieci, **bez chmury i bez aplikacji Gree+**. Klimatyzatory dodajesz **w kreatorze**, bez pisania kodu.

Co dostajesz:
- kreator sam **znajduje klimatyzatory w sieci**,
- włączanie i wyłączanie z Grentona przez wirtualny **DOUT** w vCLU (w Object Managerze wygląda jak zwykły przekaźnik),
- **termostat** w Home Assistancie i HomeKit: temperatura w pokoju, temperatura zadana, tryb,
- **tryby jako przełączniki** (auto, chłodzenie, osuszanie, wentylator, grzanie), bo termostat w vCLU nie ma listy wyboru trybu,
- w skryptach: tryb, wentylator, nawiew, światło wyświetlacza, turbo, cichy, zdrowie, X-Fan i temperatura w pokoju.

> **Status:** wersja wstępna 0.3.1. Szyfrowanie i protokół sprawdzone na symulatorze klimatyzatora zgodnym z protokołem Gree,
> **jeszcze nie na prawdziwym urządzeniu**. Jeśli coś nie działa, zajrzyj do **Debug → Logs** i daj znać, co tam widać.

Wersja 0.3.1 (Plugin API 2, vCLU 1.14 lub nowsze).

---

## Nowe w 0.3.1

- Pole kreatora **Odczyt stanu co** jest teraz wymagane (wpisz np. `5`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Czego potrzebujesz

- [ ] vCLU w wersji **1.14 lub nowszej** (kreator wtyczek jest od 1.14)
- [ ] vCLU w **tej samej sieci** co klimatyzator (ta sama podsieć, np. `192.168.1.x`). Rozgłoszenie, którym kreator szuka klimatyzatorów, nie przechodzi przez inne podsieci ani przez VPN
- [ ] Klimatyzator Gree z modułem Wi-Fi, **podłączony do Wi-Fi** (np. przez aplikację Gree+ lub EWPE Smart, jednorazowo)
- [ ] Wolny **DOUT** w vCLU (tryb *CLU with I/O*), jeśli chcesz włączać i wyłączać klimatyzator z Grentona (krok 3.3)

Nie wiesz, czy masz właściwy moduł? Zrób kreatora (krok 3). Jeśli klimatyzator się pojawi, wszystko w porządku.

---

## Krok 1. Przygotuj klimatyzator

1. Podłącz klimatyzator do domowego Wi-Fi (aplikacja Gree+ lub EWPE Smart, według instrukcji klimatyzatora). Potem aplikacja nie jest już potrzebna.
2. Zalecane: w routerze nadaj klimatyzatorowi **stały adres IP**. Wtyczka sobie poradzi i bez tego (sama znajduje klimatyzator po adresie MAC i śledzi zmianę adresu), ale stały adres przyspiesza powrót po restarcie routera.
3. Klimatyzator może być włączony albo wyłączony, nie ma to znaczenia, ale moduł Wi-Fi musi mieć zasilanie (klimatyzator podłączony do prądu).

---

## Krok 2. Zainstaluj wtyczkę w vCLU

1. W panelu vCLU wejdź w **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin` i zainstaluj **Gree**.
2. Wtyczka poprosi o **uprawnienie** UDP na porcie **7000** (to port, na którym Gree rozmawia z aplikacją), w tym rozgłoszenie, żeby znaleźć klimatyzatory. Zatwierdź je na stronie **Plugins**. Nic więcej nie potrzebuje. Od 0.3.0 także `lan`: tylko do odczytania adresu podsieci domowej.

> Wtyczka z kreatorem **nie uruchomi się, dopóki jej nie skonfigurujesz** (w logach: `skipping ...: not configured`). To normalne, przejdź do kroku 3.

---

## Krok 3. Dodaj klimatyzatory w kreatorze

Otwórz **Plugins → Gree → Konfiguruj**.

### 3.1. Ustawienia

| Pole | Co wpisać |
|---|---|
| **Odczyt stanu co** | Co ile sekund vCLU pyta klimatyzator o stan. Domyślnie 5 s. Zmiany z pilota pojawią się po tylu sekundach |
| **Klimatyzator testowy (symulator)** | Do wypróbowania wtyczki bez prawdziwego klimatyzatora (patrz niżej) |
| **Podsieć do skanowania (opcjonalnie)** | Zostaw puste. Wpisz (np. `192.168.1`) tylko wtedy, gdy kreator w kroku 3.2 niczego nie znajdzie, mimo że klimatyzator jest w tej samej sieci |

Zapisz ustawienia.

### 3.2. Wykryj klimatyzatory

Kliknij **Wykryj**. Po kilku sekundach pojawi się lista z Twoimi klimatyzatorami: adres MAC, model, adres IP i nazwa (taka, jaką klimatyzator ma w aplikacji Gree).

Nic nie znaleziono? Sprawdź po kolei:
1. czy klimatyzator jest podłączony do prądu i do Wi-Fi (zaświeć wyświetlacz pilotem i sprawdź w aplikacji Gree+, czy klimatyzator jest online),
2. czy vCLU i klimatyzator są w tej samej sieci (bez VPN, bez osobnej sieci dla gości lub IoT),
3. czy zatwierdziłeś uprawnienie UDP na stronie **Plugins** (krok 2),
4. czy router nie blokuje komunikacji między urządzeniami Wi-Fi (opcja typu *AP isolation* albo *izolacja klientów*),
5. wpisz podsieć w ustawieniach (krok 3.1), zapisz i kliknij **Wykryj** jeszcze raz.

Kreator napisze też, jeśli jakieś urządzenie odpowiedziało, ale innym protokołem (patrz **Ograniczenia** na końcu).

### 3.3. Uzupełnij wiersze

Dla każdego klimatyzatora ustaw:

| Pole | Co wpisać |
|---|---|
| **Nazwa** | Jak ma się nazywać w Home Assistancie i HomeKit, np. `Klimatyzacja salon` |
| **Pomieszczenie** | Opcjonalnie, np. `Salon` |
| **DOUT w vCLU (dla Grentona)** | Opcjonalnie. ID **wolnego DOUT** z **Registry** w panelu vCLU, np. `CLU.DOU5048`. Grenton zobaczy go jak zwykły przekaźnik |
| **Tryby jako przełączniki** | Zostaw włączone: dla klimatyzatora powstanie pięć przełączników (auto, chłodzenie, osuszanie, wentylator, grzanie). Włączony przełącznik oznacza, że klimatyzator pracuje w tym trybie; włączenie innego przełącza tryb, a wyłączenie aktywnego wyłącza klimatyzator |
| **Dodatkowe funkcje** | Opcjonalnie: bieg wentylatora 0-5, nawiew góra-dół i lewo-prawo, światło wyświetlacza, turbo, cichy, zdrowie, X-Fan, sen i tryb oszczędny jako osobne obiekty. Domyślnie wyłączone |
| **Wystaw do Home Assistant i HomeKit** | Zostaw włączone, jeśli ich używasz. Jeśli nie, nic się nie stanie |

Zapisz. Wtyczka sama wygeneruje moduł z kodem i uruchomi się (w logach pojawi się `Gree ready`, a potem dla każdego klimatyzatora `sparowano` i `online`).

### Wypróbuj bez klimatyzatora (symulator)

Chcesz zobaczyć, jak to działa, zanim kupisz albo podłączysz klimatyzator? Włącz w ustawieniach **Klimatyzator testowy (symulator)**, zapisz i kliknij **Wykryj**:
na liście pojawi się dodatkowo fikcyjny **Gree testowy (symulator)**, który odpowiada jak prawdziwy (włączanie, tryb, temperatura zadana, wentylator, nawiew).
Nie używa sieci. Dodaj go, sprawdź DOUT i termostat, a potem **cofnij**: wyłącz symulator, zapisz, usuń jego wiersz z listy i kliknij **Wykryj**, żeby wrócić do prawdziwych klimatyzatorów.

---

## Krok 4. Włączanie z Grentona (DOUT)

DOUT to „przekaźnik”, który istnieje tylko w vCLU. Wtyczka łączy go z klimatyzatorem w obie strony:

- **włączenie DOUT** w Grentonie (Object Manager, skrypt, aplikacja myGrenton) **włącza klimatyzator**, wyłączenie go wyłącza,
- włączenie lub wyłączenie klimatyzatora **pilotem** albo z aplikacji Gree przestawia DOUT (po najwyżej tylu sekundach, ile ustawiłeś w „Odczyt stanu co”),
- jeśli polecenie nie dotrze do klimatyzatora, DOUT wraca do prawdziwego stanu.

DOUT włącza klimatyzator w trybie, w którym ostatnio pracował, z ostatnią temperaturą zadaną. Tryb i temperaturę ustawisz z Home Assistanta, HomeKit albo ze skryptu (krok 5).

---

## Krok 5. Skrypty (opcjonalnie)

W module vCLU możesz sterować klimatyzatorem w pełni. Obiekt dostajesz z `create()`, tak samo jak kreator:

```lua
local gr = Plugin.getPlugin("@vonxavier/gree")
local klima = gr:create({ deviceId = "f4911e7bc3a2", name = "Salon" })

klima:on()
klima:off()
klima:setMode("cool")        -- auto, cool, dry, fan_only, heat (wlacza klimatyzator)
klima:setSetpoint(23)        -- 16 do 30
klima:setFan("auto")         -- auto, low, medium_low, medium, medium_high, high albo 0 do 5
klima:setPreset("eco")       -- none, eco, away (grzanie 8 C), boost (turbo), sleep
klima:setSwingV(3)           -- pion 0-11, poziom: setSwingH(0-6), jak pozycje w Home Assistant
klima:setSwing("vertical")   -- off, vertical, horizontal, both
klima:setLight(false)        -- swiatlo wyswietlacza
klima:setTurbo(true)
klima:setQuiet(true)
klima:setHealth(true)
klima:setXfan(true)          -- dosuszanie po wylaczeniu
klima:setSleep(true)
klima:setFresh(true)         -- świeże powietrze (modele z tą funkcją)

print(klima:getTemperature(), klima:getSetpoint(), klima:isOn(), klima:getHvacMode())

klima:onChange(function(temp, old) end)    -- zmiana temperatury lub ustawien
klima:onPower(function(new, old) end)      -- 1 wlaczona, 0 wylaczona
```

Każde polecenie przyjmuje opcjonalny ostatni argument `cb(ok)`, wywoływany po odpowiedzi klimatyzatora.
`setRaw("StHt", 1)` wysyła dowolną kolumnę protokołu Gree (np. grzanie 8 °C).

**Temperatura w pokoju.** Wiele modeli podaje ją z przesunięciem +40 (np. 63 oznacza 23 °C). Wtyczka to rozpoznaje sama (odczyt powyżej 40 minus 40).
Jeśli Twój model pokazuje błędne wartości, wpisz własne przesunięcie: `gr:create({ deviceId = "...", tempOffset = 0 })`.

---

## Jak to działa

- Klimatyzator Gree słucha na **UDP, porcie 7000**. Wtyczka rozgłasza pytanie, klimatyzatory odpowiadają swoim adresem MAC, nazwą i adresem IP.
- Raz **parujesz się** z klimatyzatorem: dostajesz od niego klucz, którym szyfrowana jest dalsza rozmowa (AES-128). Klucz wtyczka zapamiętuje, więc po restarcie vCLU nie paruje się od nowa.
- Dalej wtyczka co kilka sekund pyta o stan i wysyła polecenia. Polecenie jest od razu widoczne w vCLU, a po sekundzie potwierdzone prawdziwym stanem z klimatyzatora.
- Gdy klimatyzator przestaje odpowiadać (3 odczyty z rzędu), wtyczka uznaje go za offline i szuka go w sieci po adresie MAC. Gdy router da mu nowy adres IP, wtyczka sama go znajdzie.

Klimatyzator można równolegle sterować pilotem i aplikacją Gree+. Nic się nie psuje, wtyczka zobaczy zmianę przy najbliższym odczycie.

---

## Ograniczenia

- **Tylko protokół AES-ECB** (większość modułów Wi-Fi Gree z ostatnich lat). Nowsze moduły z szyfrowaniem **GCM** wtyczka jeszcze nie obsługuje, bo vCLU nie pozwala wysłać wymaganego dodatkowego pola uwierzytelniającego. Kreator napisze wtedy, że urządzenie odpowiada innym protokołem.
- Tylko **temperatura w stopniach Celsjusza** (16 do 30 °C, co 1 °C).
- Nawiew: wtyczka włącza i wyłącza ruch żaluzji (pionowy, poziomy, oba). Stałych pozycji żaluzji nie ustawia (użyj `setRaw("SwUpDn", 2)` do `6`).
- Klucze parowania leżą w pamięci wtyczki w vCLU (ukryte w logach i w panelu), tak jak hasła innych wtyczek.
- Wersja wstępna: sprawdzona na symulatorze, nie na prawdziwym klimatyzatorze.

---

## Problemy

| Objaw | Co zrobić |
|---|---|
| W logach `Brak gniazda UDP` | Zatwierdź uprawnienie UDP wtyczki na stronie **Plugins** |
| Kreator nic nie znajduje | Lista kroków w 3.2, w szczególności ta sama sieć i brak izolacji klientów w Wi-Fi |
| `offline, szukam w sieci` w logach | Klimatyzator jest bez prądu, ma słaby sygnał Wi-Fi albo zmienił sieć. Po powrocie wtyczka sama go znajdzie |
| `odpowiada, ale nie protokolem AES-ECB` | Nowszy moduł Wi-Fi (GCM), jeszcze nieobsługiwany |
| Polecenie nie dociera, w logach `polecenie nie dotarlo` | Klimatyzator mógł odrzucić wartość (np. temperatura poza zakresem trybu). Sprawdź, czy działa pilotem |
| Temperatura w pokoju wygląda źle | Ustaw `tempOffset` w `create()` (krok 5) |

## Nowe w 0.3.0

- vCLU 1.15+: kreator sam odczytuje podsieć domową, gdy pole podsieci jest puste. Wtyczka prosi w tym celu o nowe uprawnienie `lan` (trzeba je zatwierdzić na stronie Plugins).
- Własny kafel klimatyzacji do dashboardu (temperatura, nastawa, włącznik). W module: `section:widget("gree.klimat", "salon", "Salon", { id = "<adres MAC>" })`. Bez `id` pokazuje pierwsze urządzenie.

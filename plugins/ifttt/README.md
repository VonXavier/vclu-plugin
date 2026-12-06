# IFTTT

Łączy vCLU z IFTTT w obie strony:

- **vCLU → IFTTT:** zmiana obiektu (albo kod Lua) uruchamia Applet przez usługę Webhooks.
- **IFTTT → vCLU:** Applet wysyła polecenie na Twój tajny temat [ntfy.sh](https://ntfy.sh), a wtyczka go nasłuchuje.
  Nie otwierasz portów na routerze i nie wystawiasz vCLU do internetu.

Wymagania: vCLU 1.13 lub nowsze i konto IFTTT. **Darmowy plan wystarcza**, ale ma mało kredytów
(patrz niżej).

## Opóźnienia

Korzystanie z IFTTT może powodować kilkusekundowe opóźnienia (nawet 3-5 s), w obie strony. Polecenie
przechodzi przez zewnętrzne usługi, więc nie używaj go tam, gdzie potrzebna jest natychmiastowa reakcja.

Dłuższe opóźnienia dotyczą Appletów, których trigger odpytuje inną usługę. Na darmowym planie IFTTT
sprawdza ją co godzinę, więc polecenie do vCLU może przyjść dużo później.

## Darmowy plan i kredyty

Od 28.10.2026 darmowy plan IFTTT ma wszystkie usługi, w tym Webhooks, i 1000 kredytów miesięcznie.
Każde uruchomienie Appletu zużywa kredyty, także tego, który wysyła polecenie do vCLU. IFTTT podaje, że
darmowy plan wystarcza na prosty Applet mniej więcej raz dziennie. Koszt kroków widać przy tworzeniu
Appletu. Po wyczerpaniu kredytów Applety stają do odnowienia.

Dlatego:

- Wtyczka ma dzienny limit wysyłek (domyślnie 5, ustawiany w konfiguracji, 0 = bez limitu). Licznik
  zeruje się też po restarcie. To zabezpieczenie, a nie dokładne rozliczenie kredytów.
- Nie podpinaj często zmieniających się obiektów (czujniki ruchu, pomiary).
- Limit nie obejmuje poleceń przychodzących, bo ich kredyty zużywa Applet po stronie IFTTT.
- ntfy.sh w tej wtyczce nie wymaga płatnego konta.

## 1. Klucz Webhooks

1. Wejdź na <https://ifttt.com/maker_webhooks> i kliknij **Connect**.
2. Otwórz **Documentation**. Skopiuj klucz (Your key is: ...).

## 2. Instalacja i konfiguracja

1. **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **IFTTT**.
2. **Konfiguruj:** wklej klucz. Jeśli chcesz odbierać polecenia, włącz odbiór i wpisz dwa różne losowe ciągi:
   temat ntfy i token poleceń. Wygenerujesz je tak:

   ```bash
   openssl rand -hex 24
   ```

3. W kroku z listą dodaj powiązania: kierunek, nazwę zdarzenia lub polecenia, obiekt (z **Debug → Registry**).
4. Zapisz kod modułu i zrób **Reload Lua Runtime**.

### Co wpisać w kroku z powiązaniami

Każdy wiersz to jedno powiązanie.

| Kolumna | vCLU → IFTTT | IFTTT → vCLU |
|---|---|---|
| Kierunek | zmiana obiektu w domu uruchamia Applet | Applet steruje obiektem w domu |
| Nazwa | **Event Name** wpisany w Applecie, np. `dzwonek` | słowo, które Applet wysyła po tokenie, np. `swiatlo` |
| Kod obiektu | obiekt obserwowany, np. wejście przycisku | obiekt sterowany, np. wyjście światła |
| Do IFTTT, gdy | włączy się, wyłączy się lub każda zmiana | nie dotyczy |
| Z IFTTT: akcja | nie dotyczy | włącz, wyłącz, przełącz, impuls 1 s, ustaw wartość |

Nazwa: tylko litery bez polskich znaków, cyfry, `_` i `-`. Ścieżkę obiektu (np. `CLU123456789.DOU0001`)
skopiuj z **Debug → Registry**. W polu **Kod obiektu** wpisuje się właśnie ten kod, a nie nazwę obiektu.

## 3. vCLU → IFTTT

Applet: **If** Webhooks → *Receive a web request*, Event Name taki jak nazwa w vCLU. **Then** dowolna akcja.

Przy powiązaniu z obiektem `Value1` to ścieżka obiektu, a `Value2` to jego stan.
Przez pierwsze 10 s po starcie modułu zmiany nie są wysyłane.

Z własnego kodu:

```lua
local ifttt = Plugin.getPlugin("@vonxavier/ifttt")
ifttt:send("pralka_skonczyla", "Pralka", 42, nil, function(ok, err)
    if not ok then Logger:warn(err) end
end)
ifttt:sendJson("raport", { temp = 21.5 })  -- trigger "with a JSON payload"
```

### Pierwszy test krok po kroku

Przykład: włączenie wejścia w domu wycisza telefon z Androidem (potrzebna aplikacja IFTTT na telefonie).

**W IFTTT** utwórz Applet:

- **If:** Webhooks → **Receive a web request**. Nie wybieraj wersji *with a JSON payload*, bo powiązania
  z tabeli jej nie uruchomią (taki adres ma w sobie `/json/`).
- **Event Name:** `wycisz_telefon`. Tylko litery bez polskich znaków, cyfry, `_` i `-`.
  Nie wpisuj tu kodu obiektu (kropka jest niedozwolona).
- **Then:** Android Device → *Mute ringtone*.

**W vCLU**, w kroku z powiązaniami, dodaj jeden wiersz:

| Kierunek | Nazwa | Kod obiektu | Do IFTTT, gdy |
|---|---|---|---|
| vCLU → IFTTT | `wycisz_telefon` | np. `CLU123456789.DIN0001` | włączy się |

**Nazwa** musi być dokładnie taka sama jak Event Name. Niepotrzebne wiersze odznacz w kolumnie **Dodaj**.
Na telefonie tabelę najwygodniej przeglądać w poziomie.

Potem:

1. Kliknij **Dalej** i zapisz kod modułu w ostatnim kroku. Bez tego zmiany w tabeli nie zadziałają.
2. Zrób **Reload Lua Runtime** i odczekaj co najmniej 10 s.
3. Włącz wejście **raz** (każde uruchomienie zużywa kredyty).
4. W IFTTT otwórz Applet i sprawdź **Activity**.

Jeśli nadal widzisz **Never run**, sprawdź typ triggera, nazwę po obu stronach i kod obiektu, a potem zajrzyj
do logu vCLU. Ostatni błąd wtyczki pokazuje też akcja `status`.

Przy Webhooks i *Mute ringtone* IFTTT pokazywał (grudzień 2026) 20 + 15 kredytów, czyli około 28 uruchomień
z 1000 miesięcznie.

Adres webhooka widoczny w Applecie zawiera Twój **klucz**. Zamaż go przed udostępnieniem zrzutu ekranu lub logu.
Jeśli klucz wyciekł, wygeneruj nowy w ustawieniach Webhooks i wpisz go w konfiguracji wtyczki.

## 4. IFTTT → vCLU

Applet: **If** cokolwiek. **Then** Webhooks → *Make a web request*:

| Pole | Wartość |
|---|---|
| URL | `https://ntfy.sh/TWÓJ_TEMAT` |
| Method | `POST` |
| Content Type | `text/plain` |
| Body | `TWÓJ_TOKEN brama` |

`brama` to nazwa polecenia z powiązania. Po niej możesz dać wartość, np. `TWÓJ_TOKEN roleta 40`.
Działa też JSON: `{"token":"...","command":"roleta","value":40}`.

### Test odbioru prosto z ntfy

Sprawdza drogę do vCLU bez IFTTT i bez zużywania kredytów. Do testu wybierz zwykłe światło, nie bramę,
zamek ani alarm.

1. W konfiguracji włącz odbiór i wpisz temat oraz token poleceń.
2. Dodaj wiersz: **IFTTT → vCLU**, Nazwa `test`, Kod obiektu wyjścia światła, akcja **przełącz**.
3. Zapisz kod modułu, zrób **Reload Lua Runtime** i odczekaj 10 s.
4. W aplikacji ntfy albo na <https://ntfy.sh/app> zasubskrybuj swój temat i wyślij na nim:

   ```
   TWÓJ_TOKEN test
   ```

   Z komputera to samo robi:

   ```bash
   curl -d "TWÓJ_TOKEN test" https://ntfy.sh/TWÓJ_TEMAT
   ```

5. Światło powinno zmienić stan.

**Używaj małych liter.** Temat i token muszą się zgadzać co do wielkości liter, więc najprościej mieć w nich
tylko małe litery i cyfry (tak generuje `openssl rand -hex 24`). Pisząc na telefonie sprawdź, czy klawiatura
nie zamieniła pierwszej litery wiadomości na wielką: wtedy token się nie zgadza i polecenie jest odrzucane.
W samej nazwie polecenia wielkość liter nie ma znaczenia.

Z własnego kodu:

```lua
ifttt:onCommand("brama", function(value) _:get("CLU123456789.DOU0001"):switchOn(1000) end)
```

## 5. Akcje i stan

Akcje dla agentów i asystenta: `send` (z potwierdzeniem) i `status`. `ifttt:getState()` pokazuje, czy
wtyczka nasłuchuje, liczniki i ostatni błąd.

## 6. Bezpieczeństwo i ograniczenia

- Kto zna temat **i** token, może wysyłać polecenia. ntfy.sh to zewnętrzna usługa i widzi treść wiadomości,
  także token. Do bramy, zamków i alarmu podchodź ostrożnie.
- Temat może pojawić się w logu serwera vCLU po zerwaniu połączenia. Sam temat bez tokenu nie wykona polecenia,
  ale nie udostępniaj logów bez ich przejrzenia.
- Polecenia wysłane, gdy vCLU jest offline, przepadają. To celowe: brama nie otworzy się z opóźnieniem.
- Limity: 30 zdarzeń i 30 wiadomości na minutę. ntfy.sh ma też własne limity. Gdyby IFTTT dostawał błąd 429,
  załóż konto ntfy, wpisz jego token w konfiguracji i dodaj w Applecie w **Additional Headers**:
  `Authorization: Bearer tk_...`
- Wysyłka nie jest ponawiana, żeby Applet nie uruchomił się dwa razy.

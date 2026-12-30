# Shelly (vCLU)

Wtyczka do vCLU, która łączy **Shelly Gen2 / Gen3 / Gen4** (np. Plug M Gen3, Plus 1PM, Plus 2PM) z Grentonem.
Działa lokalnie w Twojej sieci, bez chmury Shelly. Urządzenia dodajesz **w kreatorze**, bez pisania kodu.

Co dostajesz:
- kreator sam **znajduje Shelly w sieci** (po HTTP, a przy MQTT także te widoczne na brokerze),
- sterowanie włącz / wyłącz z Grentona przez wirtualny **DOUT** w vCLU (w Object Managerze wygląda jak zwykły przekaźnik),
- pomiary: moc (W), energia (Wh), napięcie (V), prąd (A) i temperatura (°C),
- opcjonalnie pomiary jako **cechy użytkownika** na CLU, do skryptów Grentona i aplikacji myGrenton,
- opcjonalnie wystawienie do Home Assistanta i HomeKit.

Wersja 0.6.1 (Plugin API 2, vCLU 1.14 lub nowsze). Połączenie z Shelly: **HTTP** (domyślnie) albo **MQTT**, do wyboru w kreatorze osobno dla każdego urządzenia.

---

## Nowe w 0.6.1

- Pole kreatora **Pomieszczenie dla nowych urządzeń** to nowe, wymagane ustawienie (wpisz np. `Dom`). Podsieć nadal wykrywa się sama. Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Czego potrzebujesz

- [ ] vCLU w wersji **1.14 lub nowszej** (kreator wtyczek jest od 1.14)
- [ ] vCLU działające w tej samej sieci co Shelly (ta sama podsieć, np. `192.168.1.x`)
- [ ] Shelly **Gen2 lub nowsze** (Plug M Gen3, Plus, Pro, Mini Gen3 i podobne). Starsze Gen1 (np. Shelly 1, Shelly 2.5) nie działają z tą wtyczką
- [ ] Shelly podłączone do Wi-Fi i dodane w aplikacji Shelly
- [ ] **Bez hasła** na Shelly, jeśli łączysz się przez HTTP (patrz krok 1)
- [ ] Wolny **DOUT** w vCLU (tryb *CLU with I/O*), do którego przypiszesz Shelly (krok 3.3)
- [ ] Object Manager, jeśli chcesz wysyłać pomiary do Grentona (krok 5)

---

## Krok 1. Przygotuj Shelly

1. W aplikacji **Shelly** sprawdź, że urządzenie jest w sieci i działa.
2. Sprawdź, że urządzenie **nie ma hasła** (w ustawieniach urządzenia, zakładka z ikoną tarczy). Wtyczka nie obsługuje haseł Shelly w połączeniu przez HTTP, więc jeśli hasło jest, wyłącz je. Kreator pomija takie urządzenia.
3. Opcjonalnie: w zakładce **Sieci** możesz wyłączyć **Chmurę**. Wtyczka jej nie potrzebuje, ale nie musisz tego robić.

Identyfikatora urządzenia nie musisz nigdzie przepisywać, kreator znajdzie go sam.

---

## Krok 2. Zainstaluj wtyczkę w vCLU

1. W panelu vCLU wejdź w **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin` i zainstaluj **Shelly**.
2. Wtyczka poprosi o **uprawnienia**. Zatwierdź je na stronie **Plugins**. Prosi tylko o:
   - **Sieć lokalna, port 80**: HTTP do Shelly i szukanie ich w podsieci,
   - **MQTT, tylko tematy Shelly RPC**: subskrypcja `+/online`, `+/events/rpc` (oraz te same dla prefiksów z 2 i 3 poziomami, np. `+/+/online`) i `vclu/shelly/+/rpc` (odpowiedzi na komendy); publikacja tylko na `+/rpc`, `+/+/rpc`, `+/+/+/rpc` (komendy do Shelly).
   Nie korzystasz z MQTT? Na stronie **Plugins** możesz zawęzić albo wyłączyć uprawnienie MQTT, HTTP działa bez niego.

> Wtyczka z kreatorem **nie uruchomi się, dopóki jej nie skonfigurujesz** (w logach: `skipping ...: not configured`). To normalne, przejdź do kroku 3.

---

## Krok 3. Dodaj Shelly w kreatorze

Otwórz **Plugins → Shelly → Konfiguruj**.

### 3.1. Ustawienia

| Pole | Co wpisać |
|---|---|
| **Domyślne połączenie z Shelly** | `HTTP` (vCLU pyta Shelly) albo `MQTT` (Shelly wysyła zmiany do brokera, patrz krok 4). Możesz je zmienić dla każdego urządzenia |
| **Podsieć do skanowania** | Zostaw puste: vCLU 1.15+ wykryje ją sam. Inaczej trzy pierwsze liczby adresu, np. `192.168.1`. |
| **Pomieszczenie dla nowych urządzeń** | Wymagane, np. `Dom`. **Wykryj** wpisze je przy znalezionych Shelly. |
| **CLU z cechami użytkownika** | Tylko jeśli chcesz pomiary w Grentonie (krok 5). Numer CLU z **Registry**, np. `CLU221000290` |

Zapisz ustawienia.

### 3.2. Wykryj

Kliknij **Wykryj**. Kreator skanuje podsieć (kilkanaście sekund) i pokazuje **jeden wiersz na każdy przekaźnik** znalezionego Shelly: np. Plug M Gen3 ma jeden wiersz, a Plus 2PM dwa (kanał 0 i 1). Przy połączeniu MQTT kreator dodatkowo wypisze Shelly widoczne na brokerze, nawet jeśli nie odpowiedziały po HTTP.

Nie widzisz swojego Shelly? Zobacz tabelę „Kiedy coś nie działa” niżej.

### 3.3. Uzupełnij wiersze

Zostaw tylko urządzenia, które chcesz mieć w vCLU (pozostałe usuń z listy), i uzupełnij:

| Pole | Do czego służy |
|---|---|
| **Nazwa**, **Pomieszczenie** | Nazwa obiektu i pokój (przy wystawieniu do Home Assistanta i HomeKit) |
| **Połączenie** | `HTTP` albo `MQTT` dla tego urządzenia |
| **Prefiks MQTT** | Tylko gdy w Shelly zmieniłeś prefiks tematu MQTT (1 do 3 poziomów, np. `dom/kuchnia/czajnik`). Domyślny rozpoznajemy sami |
| **DOUT w vCLU (dla Grentona)** | ID wolnego DOUT, patrz niżej. To tutaj wpisujesz przypisanie do Grentona |
| **Wystaw do Home Assistant i HomeKit** | Domyślnie włączone. Nie używasz ich? Nic się nie dzieje, zostaw |
| **Cechy w Grentonie: prefiks** i **Pomiary do cech** | Tylko dla pomiarów w Grentonie, krok 5 |

**Jak wybrać DOUT.** DOUT to wirtualne wyjście, które tworzysz w kreatorze vCLU w kroku **Moduły** (np. moduł `RELAY4` ma 4 wyjścia, a `DOUT8T` ma 8). Każdy wolny DOUT możesz przypisać do jednego Shelly.

1. W panelu vCLU otwórz **Registry** i znajdź swoje wyjścia. Mają identyfikator w rodzaju `CLU.DOU5048` oraz nazwę z kreatora, np. `CLU.DOUT8T_1_DOU1`.
2. Wpisz identyfikator albo nazwę wolnego wyjścia, obie działają.
3. W Object Managerze ten sam DOUT znajdziesz pod modułem vCLU. To jego używasz w Grentonie (przyciski, sceny, skrypty), tak jak zwykłego przekaźnika.

> Nie masz wolnego DOUT? Dodaj moduł w kreatorze vCLU albo użyj takiego, którego jeszcze do niczego nie przypisałeś. Bez DOUT Shelly też działa w vCLU (np. w Home Assistancie), tylko Grenton go nie zobaczy.

### 3.4. Zapisz

Zapisz. Kreator pokaże wygenerowany moduł (plik `modules/plugins/vonxavier__shelly.lua`) do akceptacji i doda go do ładowania. Plik tworzy kreator, więc zmiany rób **w kreatorze**, nie ręcznie w pliku (następny zapis go nadpisze).

Nowe Shelly dodajesz później tak samo: **Konfiguruj → Wykryj → uzupełnij → Zapisz**.

### 3.5. Sprawdź

1. W **Debug → Logs** wyszukaj `Shelly`. Za kilka sekund powinna być linia:
   `Shelly 907069747f40 online @ 192.168.1.33`
2. Wciśnij przycisk na gniazdku Shelly. DOUT w Object Managerze powinien zmienić stan.
3. Przełącz DOUT w Grentonie (z Object Managera albo ze skryptu). Gniazdko powinno kliknąć.

Jeśli komenda do Shelly się nie uda (np. gniazdko jest odłączone), DOUT sam wraca do prawdziwego stanu.

> **Home Assistant i HomeKit.** Wystawienie (`expose`) działa dla Home Assistanta, HomeKit i MQTT, a nie dla Grentona (dla Grentona służy DOUT). Jeśli ich nie używasz, wyłącz to pole albo je zignoruj.

---

## Krok 4 (opcjonalny). Połączenie przez MQTT zamiast HTTP

Domyślnie wtyczka co 2 sekundy pyta Shelly o stan przez HTTP. Przez **MQTT** to Shelly samo wysyła zmiany do brokera, więc:
- zmiany (np. wciśnięcie przycisku na gniazdku) widać od razu, bez odpytywania,
- wtyczka nie musi znać ani szukać adresu IP Shelly,
- jest mniej ruchu w sieci.

Wymaga **brokera MQTT**, do którego podłączone jest vCLU. Shelly musi łączyć się z tym samym brokerem.

### 4.1. Sprawdź, z jakim brokerem łączy się vCLU

1. W panelu vCLU wejdź w **Integracje → MQTT**.
2. Zapisz **adres** i **port** brokera (zwykle `1883`) oraz **login i hasło**, jeśli broker ich wymaga. Status u góry powinien pokazywać, że vCLU jest połączone.

### 4.2. Ustaw MQTT w Shelly

1. W aplikacji **Shelly** otwórz urządzenie, potem **Ustawienia** i zakładkę **Sieci** (ikona globu). Rozwiń **MQTT**.
2. Zaznacz **Włączyć**.
3. W polu z adresem serwera wpisz adres brokera z kroku 4.1 razem z portem, np. `192.168.1.10:1883`.
4. Jeśli broker wymaga logowania, wpisz **nazwę użytkownika** i **hasło**.
5. Zostaw zaznaczone **Powiadomienia o stanie RPC przez MQTT**. Identyfikator klienta zostaw domyślny. **Prefiks tematu** najlepiej też zostaw domyślny (np. `shellyplugmg3-907069747f40`), wtedy wtyczka rozpozna urządzenie sama. Własny prefiks też działa, wpisz go wtedy w polu **Prefiks MQTT** w kreatorze.
6. Kliknij **Zapisz**. Shelly poprosi o **ponowne uruchomienie** urządzenia (w ustawieniach urządzenia jest pozycja **Ponowne uruchomienie**). Wykonaj je.
7. Po restarcie wróć do zakładki MQTT. Czerwony komunikat **Urządzenie jest odłączone** powinien zniknąć.

### 4.3. Wybierz MQTT w kreatorze

W **Konfiguruj** ustaw **Domyślne połączenie** na `MQTT`, kliknij **Wykryj** i zapisz. Albo zmień **Połączenie** tylko przy wybranych urządzeniach. Prefiks MQTT może mieć **od 1 do 3 poziomów**, bez `+`, `#`, bez `/` na początku i na końcu, i nie może zaczynać się od `vclu/shelly/` (tam Shelly odsyła wtyczce odpowiedzi).

### 4.4. Sprawdź

1. W **Debug → Logs** wyszukaj `Shelly`. Powinny pojawić się linie `temat MQTT shellyplugmg3-907069747f40` i `Shelly 907069747f40 online`.
2. Wciśnij przycisk na gniazdku. DOUT w Object Managerze powinien zmienić stan od razu.

> Nie możesz używać HTTP i MQTT naraz dla tego samego Shelly. Chcesz wrócić do HTTP? Zmień **Połączenie** na `HTTP` i zapisz.

---

## Krok 5 (opcjonalny). Pomiary w Grentonie jako cechy użytkownika

Dzięki temu moc, energię i inne pomiary zobaczysz w Object Managerze, w skryptach Grentona i w aplikacji myGrenton. W Object Managerze tworzysz na CLU **cechę użytkownika** (zwykłe pole z liczbą), a wtyczka sama wpisuje do niej aktualny pomiar.

### 5.1. Wybierz pomiary

| Pomiar | Nazwa w kreatorze | Jednostka |
|---|---|---|
| Moc | `moc` | W |
| Energia (licznik całkowity) | `energia` | Wh |
| Napięcie | `napiecie` | V |
| Prąd | `prad` | A |
| Temperatura | `temperatura` | °C |

Na początek wystarczą `moc` i `energia`.

### 5.2. Utwórz cechy w Object Managerze

Dla każdego wybranego pomiaru:

1. W Object Managerze rozwiń swój **CLU**.
2. Otwórz **Cechy użytkownika** i dodaj nową cechę.
3. Wpisz:
   - **nazwa**: `shelly_gniazdo_moc` (początek `shelly_gniazdo` wymyślasz sam, na końcu jest nazwa pomiaru z tabeli),
   - **typ**: `NUMBER`,
   - **wartość początkowa**: `0`.
4. Powtórz dla kolejnych, np. `shelly_gniazdo_energia`.
5. **Wyślij konfigurację do CLU.**

> Nazwa cechy może mieć tylko litery, cyfry i znak `_`. Bez spacji i polskich znaków.

### 5.3. Wpisz to w kreatorze

1. W **Konfiguruj**, w ustawieniach, wpisz w **CLU z cechami użytkownika** numer swojego CLU z **Registry**, np. `CLU221000290`.
2. Przy urządzeniu wpisz **Cechy w Grentonie: prefiks** (`shelly_gniazdo`) i **Pomiary do cech** (`moc,energia`).
3. Zapisz.

Wtyczka dokleja `_` i nazwę pomiaru, więc dla powyższego wpisu zapisze do cech `shelly_gniazdo_moc` i `shelly_gniazdo_energia`. Nazwy cech w Object Managerze muszą się z tym zgadzać co do litery.

### 5.4. Sprawdź

1. Włącz coś w gniazdku, np. czajnik albo lampkę.
2. W Object Managerze odczytaj cechę `shelly_gniazdo_moc` na CLU. Powinna pokazywać pobieraną moc.
3. To samo zobaczysz w aplikacji myGrenton, jeśli dodasz cechę do widżetu.

### Dobrze wiedzieć

- **Kiedy cecha się odświeża:** wtyczka zapisuje pomiary, gdy moc zmieni się o co najmniej 1 W, oraz co 5 minut. Napięcie i temperatura też są wysyłane w tych momentach.
- **Skrypty Grentona:** w Object Managerze nie da się podpiąć skryptu pod zmianę cechy. Skrypt przeczyta nową wartość dopiero wtedy, gdy sam się uruchomi (przycisk, zegar). Aplikacja myGrenton pokazuje nową wartość od razu.
- **Po restarcie CLU** cecha wraca do wartości początkowej z Object Managera i zostanie uzupełniona przy następnym zapisie (maksymalnie po 5 minutach).
- **Kilka Shelly:** każde ma własny prefiks, np. `shelly_pralka`, i własne cechy.
- Nie wysyłasz pomiarów do Grentona? Pomiń ten krok i zostaw pola puste.

---

## Kiedy coś nie działa

| Objaw | Co zrobić |
|---|---|
| Wtyczka w logach: `not configured` | Otwórz **Konfiguruj**, zapisz ustawienia i listę urządzeń (krok 3) |
| **Wykryj** nic nie znajduje | Sprawdź podsieć w ustawieniach (zapisz je przed **Wykryj**), czy Shelly jest Gen2 lub nowsze, czy nie ma hasła i czy vCLU jest w tej samej sieci. Przy MQTT sprawdź krok 4.2 |
| Shelly z hasłem nie ma na liście | Wyłącz hasło w Shelly (krok 1) albo użyj MQTT |
| W logach nie ma `online` | Sprawdź, czy Shelly ma Wi-Fi i czy jest w tej samej podsieci co vCLU |
| W logach: `ma wlaczone haslo` | Wyłącz hasło w Shelly (krok 1) |
| `Nie znaleziono Shelly ... kolejny skan za` | Urządzenia nie ma w podsieci. Wtyczka szuka dalej coraz rzadziej (do 10 minut). Sprawdź podsieć w ustawieniach |
| Po aktualizacji MQTT nic nie robi, HTTP działa | Zatwierdź uprawnienie MQTT na stronie **Plugins** i sprawdź, czy nie jest zawężone tak, że nie obejmuje Twojego prefiksu |
| MQTT: w logach nie ma `temat MQTT` | Shelly nie jest połączone z brokerem. Sprawdź w Shelly zakładkę MQTT (adres, port, login, brak komunikatu o odłączeniu) i czy to ten sam broker co w vCLU (**Integracje → MQTT**) |
| MQTT: jest `online`, ale komenda kończy się `timeout` | Sprawdź w Shelly, czy RPC przez MQTT nie zostało wyłączone, i czy broker przepuszcza tematy z prefiksem Shelly |
| MQTT: urządzenie wciąż `offline` po restarcie Shelly | Poczekaj kilkanaście sekund na ponowne połączenie z brokerem. Jeśli to nie pomaga, zrestartuj Shelly jeszcze raz |
| W logach: `nie znaleziono DOUT` | Sprawdź ID w **Registry** i wpisz je w kreatorze dokładnie tak, jak jest w panelu (np. `CLU.DOU5048`) |
| DOUT w Grentonie nie reaguje na Shelly | Sprawdź, czy w logach Shelly jest `online`, i czy ten sam DOUT nie jest przypisany do innego urządzenia |
| Cecha w Object Managerze się nie zmienia | Sprawdź numer CLU w ustawieniach kreatora, nazwę cechy (litera po literze), czy cecha jest typu `NUMBER` i czy konfiguracja została wysłana do CLU |
| Napięcie i temperatura się nie zmieniają | To normalne, są wysyłane przy zmianie mocy lub co 5 minut |

---

## Dla zaawansowanych

Kreator generuje moduł, który woła `create()`. Możesz robić to też samodzielnie w swoim module, np. gdy chcesz własną logikę. Nie dodawaj wtedy tego samego urządzenia i w kreatorze, i w kodzie.

### Opcje `create()`

```lua
local sh = Plugin.getPlugin("@vonxavier/shelly")
local gniazdo = sh:create({ deviceId = "907069747f40", channel = 0, name = "Gniazdo" })
```

| opcja | domyślnie | opis |
|---|---|---|
| `deviceId` | - | ID urządzenia (zalecane). Może być też pełne `shellyplugmg3-907069747f40` |
| `channel` | `0` | numer kanału (`switch:N`), np. 0 i 1 w Shelly Plus 2PM |
| `name` | - | nazwa wyświetlana |
| `id` | `shelly_<deviceId>_<channel>` | stały identyfikator dla `expose()` |
| `ip` | - | podpowiedź adresu (tylko transport `http`) |
| `subnet` | z ustawień | podsieć do skanowania (3 pierwsze oktety) |
| `polling`, `pollInterval` | `true`, `2` s | odpytywanie stanu (tylko transport `http`) |
| `transport` | z ustawień | `"http"` albo `"mqtt"` |
| `topic` | id Shelly | prefiks tematu MQTT, tylko gdy go zmieniłeś w Shelly (transport `mqtt`, 1 do 3 poziomów) |

### Sterowanie i zdarzenia

```lua
gniazdo:on()
gniazdo:off()
gniazdo:toggle()
gniazdo:onChange(function(new, old) print(new) end)
gniazdo:onMeasure(function(m) print(m.power, m.voltage) end)
```

### Pomiary

`getPower()` (W), `getVoltage()` (V), `getCurrent()` (A), `getFrequency()` (Hz),
`getEnergy()` (Wh, licznik całkowity), `getTemperature()` (°C).

### Funkcje pluginu

`plugin:setSubnet("192.168.0")`, `plugin:scan()`, `plugin:getDevices()`, `plugin:getDiscovered()`.

Drugie `create()` z tym samym `id` (to samo urządzenie i kanał) zwraca istniejący obiekt i wypisuje błąd w logach.

### Wymagania, uprawnienia i ograniczenia

- vCLU 1.14 lub nowsze (Plugin API 2, kreator).
- Uprawnienia: `lan` tylko port 80; `mqtt` subskrypcja `+/online`, `+/+/online`, `+/+/+/online`, `+/events/rpc`, `+/+/events/rpc`, `+/+/+/events/rpc`, `vclu/shelly/+/rpc`, publikacja `+/rpc`, `+/+/rpc`, `+/+/+/rpc`. Bez internetu.
- Shelly Gen2 lub nowszy (RPC). Gen1 (`/relay/0`) nie jest obsługiwany.
- Transport `http`: urządzenie bez hasła (`auth_en = false`). Transport `mqtt`: broker MQTT wspólny dla vCLU i Shelly.
- Obsługiwany komponent `switch`. Rolety, światła i wejścia dojdą później.
- Wtyczka sama nie zmienia stanu obiektów vCLU (np. DOUT), więc przypisanie do DOUT robi wygenerowany moduł.

---

## Aktualizacja z 0.4.x

- Wtyczka ma teraz kreator, więc po aktualizacji **nie uruchomi się, dopóki jej nie skonfigurujesz** (krok 3). Do tego czasu `Plugin.getPlugin("@vonxavier/shelly")` w Twoich modułach zwraca `nil`.
- Masz własny plik `modules/shelly.lua` (z poprzednich wersji)? Najprościej przenieść urządzenia do kreatora (**Wykryj**, wpisz DOUT i cechy jak w krok 3.3 i 5.3) i usunąć stary plik, żeby urządzenia nie były tworzone dwa razy. Możesz też zostawić stary plik i tylko przejść kreator (zapisać z pustą listą urządzeń), wtedy wtyczka się uruchomi, a Twój kod działa jak dotąd.
- Domyślne połączenie (`transport`) w ustawieniach kreatora zastępuje wartość w `create()`, gdy jej nie podasz.

## Nowe w 0.6.0

- Pole kreatora „Wyłącz sam po (minuty)” (vCLU 1.16+). Działa też po włączeniu przyciskiem na ścianie.
- vCLU 1.15+: puste pole podsieci oznacza wykrycie jej z vCLU. Jeśli masz zapisane `192.168.1`, wyczyść pole, żeby włączyć wykrywanie.

## Zmiany

### 0.5.0
- Kreator (`form.json`): ustawienia (domyślne połączenie, podsieć, CLU), **Wykryj** (skan podsieci po HTTP i urządzenia widoczne w MQTT, jeden wiersz na przekaźnik), przypisanie do DOUT, wystawienie do Home Assistanta i HomeKit oraz cechy użytkownika Grentona. Moduł generuje kreator (`modules/plugins/vonxavier__shelly.lua`).
- Wymaga vCLU 1.14.
- Plik `shelly.lua` do ręcznego wklejenia został usunięty, zastąpił go kreator.

### 0.4.0
- Plugin API 2: `api: 2`, najwęższe uprawnienia (`lan` port 80, tematy MQTT tylko Shelly RPC).
- Własny prefiks tematu MQTT sprawdzany w `create()` (1-3 poziomy, bez `+` i `#`).
- Skan podsieci rzadziej, gdy urządzenia brak (30 s, potem 60 s ... do 10 min). Skan nie dotyka już urządzeń na MQTT.
- Drugie `create()` z tym samym `id` zwraca istniejący obiekt.
- Poprawka: `plugin:setTimeout` w runtime vCLU 1.13 przyjmuje `(fn, ms)`, a dokumentacja `(ms, fn)`. Wtyczka działa z obiema kolejnościami.

### 0.3.1
- Transport MQTT obok HTTP.

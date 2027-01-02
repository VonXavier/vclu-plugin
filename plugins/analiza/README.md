# Analiza Grenton (@vonxavier/analiza) 0.20.1

Analiza instalacji Grentona na żywo w przeglądarce. Moduł tylko czyta stany i pyta CLU o czas pracy, niczego nie przełącza.

Wymagania: vCLU 1.14 lub nowszy. Inne pluginy nie są potrzebne.

## Instalacja

1. Zainstaluj plugin, w **Konfiguruj** ustaw hasło (co najmniej 8 znaków).
2. Obejrzyj kod modułu pokazany przez kreator i zapisz.
3. Otwórz `http://<adres vCLU>:8081/analiza` (login `admin`).

**Port.** vCLU ma jeden serwer HTTP dla wszystkich modułów, a port ustala ten, który uruchomi go pierwszy. Jeśli inny
moduł ładuje się wcześniej, strona jest na jego porcie. Wpisz wtedy ten port w **Konfiguruj**.

## Co pokazuje

| Zakładka | Zawartość |
|---|---|
| Na żywo | zdarzenia z filtrem (kto wywołał), najaktywniejsze obiekty z 24 h, alarm przy 10 zmianach w 10 s, zapis CSV |
| Zdrowie | dla każdego CLU: czas odpowiedzi, czas pracy, restarty, błędy; lista wszystkich obiektów i stanów |
| Audyt | pętle, odwołania do nieistniejących obiektów, nieużywane wejścia, wyjścia i skrypty, domyślne nazwy |
| Mapa | co czym steruje, z kodem zdarzeń i skryptów |

## Nowe w 0.16.0

- Od vCLU 1.17 powiadomienia wysyłane do wszystkich mają własnego nadawcę `analiza`: na stronie Powiadomienia można go osobno wyciszyć albo wybrać mu kanały. Powiadomienia tylko dla administratorów i na starszym vCLU idą jak dotąd. Po aktualizacji otwórz kreator i zapisz moduł ponownie.

## Nowe w 0.2.0

- **Historia:** wykresy zdarzeń z 24 h i 7 dni, czasy odpowiedzi i błędy CLU z 7 dni; zapis co minutę (opcja).
- **Obiekt:** kliknij nazwę, żeby zobaczyć historię, kto przełączał i łączny czas włączenia.
- **Powiadomienia** w aplikacji vclu: CLU nie odpowiada, wróciło, restart, seria przełączeń (opcja).
- **Kafelek** w Dashboardach otwierający stronę, pod portem z ustawień (od 0.5.1 opcja, domyślnie wyłączona).

## Zakładki typów (0.5.0)

Nad zdarzeniami i listą obiektów są przyciski typów (wyjścia, wejścia, rolety, zasilanie itd.), tylko dla typów
obecnych w instalacji. Wybór pamięta przeglądarka.

## Filtry (0.4.0)

W zakładce **Filtry** (albo z karty obiektu) ustawiasz reguły, np. dla `Voltage`, który zmienia się bez przerwy.
Obiekt to pełne id, fragment nazwy lub wzorzec z `*`.

| Tryb | Co trafia do logu |
|---|---|
| ignoruj całkiem | nic |
| przenieś do zakładki | zmiany w osobnej zakładce „Na żywo” (istniejącej lub nowej) |
| przekroczenie i powrót | tylko chwila wyjścia poza `min`–`maks.` i powrotu |
| zmiany poza zakresem | każda zmiana, dopóki wartość jest poza zakresem |
| zmiany w zakresie | każda zmiana, dopóki wartość jest w zakresie |

Można podać samo `min` albo samo `maks.`. Zakładkę najłatwiej utworzyć z karty obiektu (kliknij nazwę). Każda ma osobny bufor 200 zdarzeń, który nie
przetrwa restartu. Przeniesione obiekty znikają z „Najaktywniejszych”.

Pominięte zmiany nie liczą się w statystykach, alarmach ani w InfluxDB.
Reguły działają od razu, bez zapisywania modułu, i przetrwają restart.

## Alerty (0.9.0)

Zakładka **Alerty** sprawdza co minutę:

| Poziom | Co wykrywa |
|---|---|
| Błąd | CLU nie odpowiada; zasilanie modułu poza 21,6–26,4 V |
| Uwaga | restart CLU, seria przełączeń, 5+ nieudanych pytań, odpowiedź ponad 1 s, błędy InfluxDB i paczek logów |
| Drobne | pojedyncze nieudane pytania, odpowiedź ponad 300 ms, zasilanie poza 22,8–25,2 V, ponad 200 przełączeń w 24 h |

Pod **Szczegóły** (od 0.10.0) są pomiary, ostatnie zmiany obiektu, ruch w 5 minut przed alertem, możliwe
przyczyny i co sprawdzić. Seria przełączeń to skoki tam i z powrotem; równy ruch rolety nie jest alarmem. Alert można wyciszyć. Napięcia są sprawdzane także dla obiektów wykluczonych filtrami. Lista minionych czyści się po restarcie.

## Pod obserwacją (0.11.0)

Do 20 obiektów (dodawanych w zakładce lub z karty obiektu) z dokładniejszą diagnostyką: odstępy między zmianami,
szybkie zmiany, min/średnia/maks., czas w stanach, kto zmieniał, godziny, wykres, ostatnie 100 zmian i CSV (300).
Filtry na to nie wpływają. Przy włączonych paczkach logów (od 0.12.0) zmiany trafiają też do
`analiza-log-RRRR-MM-DD-obs.csv` (te same limity i pobieranie), a zebrane statystyki do `analiza-obserwacja.json`,
więc przetrwają restart. Bez paczek zostaje po restarcie tylko lista.

## Najaktywniejsze

Od 0.13.0 przy każdej pozycji jest zakres wartości z ostatnich 24 h (min i maks.), liczony od startu modułu,
łącznie ze zmianami pominiętymi przez filtry z zakresem.

## Paczki logów (opcja)

Po włączeniu **Codziennych paczek logów** moduł dopisuje zdarzenia (po filtrach) do pliku
`analiza-log-RRRR-MM-DD.csv` w katalogu danych vCLU; po 100 MB w ciągu doby otwiera następną paczkę. Zakładka
**Paczki** pozwala je pobrać, ale nie usunąć. Pliki nie są kompresowane.

| Ustawienie | Działanie |
|---|---|
| Limit miejsca | domyślnie 10 GB |
| Trzymaj ostatnie X dni | starsze paczki są usuwane (0 = wyłączone) |
| Po osiągnięciu limitu | usuwaj najstarsze (domyślnie) albo zatrzymaj zapis |

## InfluxDB i Grafana (opcja)

Domyślnie wyłączone. Potrzebne InfluxDB 1.8+ lub 2.x, bez dodatkowych pluginów. W **Konfiguruj** włącz wysyłanie
i podaj adres, token (1.x: `użytkownik:hasło`) oraz bucket (1.x: `baza/polityka`, baza musi istnieć). Co minutę
trafiają tam: `analiza_activity` (liczba zmian każdego obiektu) i `analiza_clu` (czas odpowiedzi, błędy, czas pracy).

Dashboard: pobierz [grafana/analiza-grenton.json](grafana/analiza-grenton.json), w Grafanie wybierz
**Dashboards → New → Import**, wgraj plik i wskaż źródło danych InfluxDB z językiem InfluxQL.

## Audyt i mapa

Wczytaj projekt `.omp` albo pliki `om.lua` i `user.lua`, albo, jeśli masz plugin
[OM](../om/README.md) z kopią projektu, użyj **Pobierz z pluginu OM**. Pliki są analizowane w przeglądarce. Z projektu czytane są tylko `system.xml` i skrypty,
bez `properties.xml` z kluczami. Analiza kodu jest przybliżona: odwołań budowanych dynamicznie nie widzi.

## Moduł i bezpieczeństwo

Z włączonymi paczkami moduł zapisuje też pliki w katalogu danych vCLU.

Plugin nie prosi o uprawnienia. Wygenerowany moduł działa jak każdy moduł vCLU, czyli poza piaskownicą pluginów:
czyta rejestr i zdarzenia, pyta CLU o `get(0)` i wystawia stronę za hasłem po HTTP (bez szyfrowania, używaj w sieci
domowej albo przez VPN). Historia (opcjonalnie) trafia do magazynu vCLU; bez tej opcji znika po restarcie.

## Obserwacja CLU i wolne odpowiedzi (0.14.0)

W „Pod obserwacją” można wpisać samo id CLU: zapisywany jest każdy pomiar czasu odpowiedzi (ostatnie 300),
z wykresem, CSV i liczbą restartów. Alert „odpowiada wolno” korzysta z mediany 10 ostatnich odpowiedzi,
więc jedna lub dwie długie go nie wywołują; przy 3 z 10 powyżej 1 s pojawia się „miewa długie odpowiedzi”.

## Nowości 0.15.0

- **Czarna skrzynka** (Zdrowie): przy restarcie CLU lub 3 pytaniach bez odpowiedzi zapisuje zdarzenia z ok. 5 minut przed
  (10 ostatnich przypadków, `analiza-skrzynka.json`).
- **Własne alarmy** (Alerty): obiekt włączony / wyłączony / poniżej / powyżej dłużej niż podane minuty, opcjonalnie z powiadomieniem.
- **Czujnik milczy** (alert drobny): czujnik liczbowy, który zwykle zmienia się często, nie zmienia się od co najmniej 6 h.
- **Zmiany obiektów** (Audyt): dodane, usunięte i przemianowane obiekty CLU widziane przez vCLU.
- **Czas pracy**: czas włączenia i liczba załączeń wyjść, ściemniaczy i LED (14 dni).
- **Oś czasu**: do 6 obiektów na wspólnej osi i lista „co po czym”.
- **Raport**: dzienne podsumowanie (30 dni), bez powiadomień.

Dane trafiają do `analiza-dane.json` w katalogu danych vCLU, jeśli włączony jest zapis historii.

## Wydajność (0.15.1)

Zapis `analiza-dane.json` co 10 minut zamiast co minutę, spis obiektów w osobnym pliku, mniej pracy przy każdej zmianie stanu,
strona w ukrytej karcie nie odpytuje modułu. Opcja „Raport, czas pracy, czujniki, czarna skrzynka” wyłącza te funkcje
całkiem. Pamięć modułu widać na górze strony i w logu co 10 minut.

0.16.2: poprawiony odczyt pamięci modułu, plik danych przycinany do najaktywniejszych obiektów (krótszy zapis), raport z 14 dni, zapis co 15 minut.

## Pamięć Lua w CLU (0.17.0)

Co kilka minut (ustawienie, domyślnie 5) jedno zapytanie `collectgarbage('count')` do każdego zdalnego CLU. W zakładce Zdrowie:
aktualna pamięć, min/maks. od startu CLU, trend KB/h i prognoza, kiedy pamięć dojdzie do poziomu sprzed ostatniego restartu.
Po restarcie CLU zaczyna się nowa seria. Zrzut czarnej skrzynki zawiera ostatnie ok. 24 pomiary. Po 3 błędach z rzędu pomiar
dla danego CLU wyłącza się („nieobsługiwany”). Seria (600 pomiarów) trafia do `analiza-dane.json`, a przy włączonym InfluxDB
do pomiaru `analiza_clu_pamiec`.

Opcjonalne **sprzątanie pamięci CLU co N minut** (domyślnie wyłączone, N od 30): pomiar, `collectgarbage('collect')`, pomiar;
wynik w logu „[ANALIZA] CLU… pamięć: przed X KB, po Y KB”.

## Wydajność (0.18.0)

- Moduł nie woła już `collectgarbage`: w gopher-lua to pełny GC zatrzymujący pętlę vCLU (wcześniej co 10 minut i przy każdym
  odświeżeniu strony), a czas rósł razem ze stertą.
- Zapisy plików (`analiza-dane.json`, obserwacja, spis obiektów, skrzynka), spis obiektów i porządki idą w kawałkach po ok. 20 ms.
- `/api/live` zwraca najwyżej 500 zdarzeń (`since=0` tylko ostatnie 500).
- Alerty: „bardzo częste przełączanie” liczone co 5 minut osobno, szczegóły alertów odświeżane co 5 minut.
- Zakładka Zdrowie: tabela odpowiedzi CLU wolniejszych niż 150 ms z informacją, czy pętla vCLU była wtedy zablokowana
  (tik kontrolny co 250 ms), ostatni wolny timer Analizy oraz rozmiary tablic modułu (też w logu co 10 minut).
- Zapytania do CLU mają limit czasu (30 s), a liczba zapytań bez odpowiedzi jest w rozmiarach tablic (`oczekujace`).

## 0.18.1

- Przycisk „Pauza” na stronie naprawdę wstrzymuje odpytywanie vCLU (na żywo, obserwacja, alerty, czas pracy, raport). „Wznów” odświeża od razu. Moduł po stronie vCLU dalej zbiera dane.

## 0.19.0

- „Pauza” zatrzymuje cały moduł: nie zbiera zdarzeń, nie liczy alertów i raportów, nie pyta CLU (sonda, pamięć), nie zapisuje plików, archiwum ani InfluxDB. Stan zapisuje się tuż przed zatrzymaniem. „Wznów” (przycisk w Na żywo) uruchamia wszystko od nowa. Pauza nie przetrwa restartu vCLU ani ponownego zapisu modułu.

## 0.19.1

- Naprawa wycieku pamięci: kubełki godzinowe (`stats[].hours`, `zakresy[]`) miały klucz liczbowy równy numerowi godziny od epoki (~500 tys.), a gopher-lua dopełnia wtedy część tablicową nilami (ok. 9 MB na każdy obiekt). Klucze są teraz tekstowe (`"h<godzina>"`). Wyniki (zmiany w 24 h, min/maks., częste zmiany) bez zmian.

## Licznik clientRegister (0.20.0)

Na karcie każdego CLU (Zdrowie) jest licznik rejestracji subskrypcji (`SYSTEM:clientRegister`) od startu CLU:
- `rej`: liczba clientRegister (nowa sesja i każde odnowienie), `obj`: suma obiektów w nich, tempo na godzinę, liczba sesji i batchSize;
- historia 20 ostatnich cykli (od restartu do restartu) z informacją, czy cykl był liczony w całości;
- limit z mediany pełnych cykli i prognoza restartu (od 1 pełnego cyklu; przy mniej niż 3 cyklach z dopiskiem „szacunek z N cykli”);
- informacja, gdy CLU przekroczy 1,5× dawnego limitu bez restartu (np. po aktualizacji firmware).

Licznik tylko obserwuje `RemoteSubscription.activeSubscriptions` co 10 s (nie podmienia żadnej funkcji i nie wysyła nic do CLU).
Cykl jest „pełny”, jeśli liczenie zaczęło się przy restarcie CLU i nie było przerwy (restart vCLU, przeładowanie wtyczki, pauza,
luka dłuższa niż 2× ttl). Stan przeżywa restart vCLU (persist), o ile włączone jest zapisywanie historii.
Licznik przy wyłączonym Sync po prostu nie rośnie. Rozmiar historii cykli jest w raporcie „tablice” (`rejCykle`, `rejProbki`).

## 0.20.1

- Naprawa błędu kompilacji „too many local variables” z 0.20.0: wygenerowany moduł miał 203 zmienne lokalne najwyższego poziomu
  (limit Lua 5.1 i gopher-lua to 200). Ponad 50 rzadziej wołanych funkcji pomocniczych jest teraz polami jednej tabeli `FN`
  (zostało 148 zmiennych lokalnych). Zachowanie wtyczki bez zmian.
- Kontrola przed wydaniem: `python3 -I tools/analiza-kontrola.py` składa cały wygenerowany moduł, kompiluje go w Lua 5.1
  (oraz `luac5.1 -p`, jeśli jest w systemie), liczy zmienne lokalne najwyższego poziomu (zapas do 200, próg ostrzeżenia 170)
  i sprawdza stronę (`node --check`).

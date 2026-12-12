# OM: odczyt i zapis CLU (@vonxavier/om) 0.1.0

Odczyt i zapis konfiguracji CLU z vCLU, na poziomie ramek Grentona i TFTP, jak robi to Object Manager, ale bez
Javy: kopie zapasowe plików z CLU, wykrywanie zmian projektu, różnice między wersjami, przywracanie ze sprawdzeniem
i restartem, zmienne użytkownika i skrypty CLU.

Wymagania: vCLU 1.14 lub nowszy, klucz i IV projektu Grenton, zgody **clu** i **tftp** w panelu pluginu.

> **Status:** logika (ramki, kolejka, kopie, wykrywanie zmian, diff, przywracanie z odczytem kontrolnym, ponawianie
> przy utraconym pakiecie) sprawdzona na atrapie CLU w interpreterze Lua 5.1, z prawdziwym AES-CBC. **Na żywym CLU
> jeszcze nie.** Zacznij od odczytu (kopia, info), zapis zostaw na koniec.

## Uprawnienia i bezpieczeństwo

| Zgoda | Co daje | Kto ją nadaje |
|---|---|---|
| `clu` | gniazdo UDP do portu 1234 CLU, szyfr CLU z kluczem podanym w ustawieniach | Ty, w panelu pluginu (instalacja jej nie nadaje) |
| `tftp` | klient TFTP: odczyt i zapis plików na CLU | Ty, osobno, bo TFTP nie ma uwierzytelniania |

Razem to pełna kontrola nad CLU, więc:

- **Plugin nie zawiera żadnych kluczy Grentona.** Klucz i IV projektu (oraz opcjonalnie rozgłoszeniowy) wpisujesz
  w ustawieniach, trafiają do sekretów pluginu, nie do konfiguracji ani do logów.
- **Zapis jest domyślnie wyłączony** (`Zezwól na zapis do CLU`). Bez niego plugin tylko czyta: kopia, info, diff, zmienne.
  Zapis plików, restart, `var_set` i `run` działają dopiero po włączeniu.
- **Przed każdym zapisem plików powstaje kopia bezpieczeństwa** obecnego stanu CLU, a po każdym pliku jest odczyt
  kontrolny (suma SHA-256). Przy błędzie wynik podaje numer kopii, do której wrócisz.
- Akcje zapisujące mają `confirm`: agent albo asystent pyta Cię przed wykonaniem.
- Przywracać można tylko kopie **tego samego CLU** (kopie są przypisane do CLU, nie da się wgrać plików innego CLU).
- Plugin nie przejmuje ani nie zmienia kluczy CLU (nie wysyła SetKey ani zmiany IP).

## Jak użyć

1. Zainstaluj plugin, w **Konfiguruj** wpisz: adres IP serwera vCLU (tak jak widzą go CLU), klucz i IV projektu
   (16 bajtów: base64 albo 32 znaki hex; te same, które masz w vCLU dla prawdziwego CLU).
2. W kroku 2 dodaj CLU: nazwa i adres IP. **Id z Object Managera** (np. `CLU221000290`) podaj, jeśli chcesz pytać o
   firmware, zmienne i skrypty. Kopie plików działają bez niego. Przycisk **Wykryj** działa po podaniu klucza i IV
   rozgłoszeniowego i zgodzie na wykrywanie w panelu.
3. W panelu pluginu zaznacz zgody `clu` i `tftp` (dla `clu` wpisz adresy swoich CLU).
4. Otwórz dashboard **OM: CLU**: **Kopia teraz** czyta pliki i zapisuje wersję. Pierwsza kopia to punkt odniesienia,
   każda następna powstaje tylko wtedy, gdy któryś plik się zmienił.

Konfiguracja CLU w Grentonie to pliki na dysku `a:` CLU: `MAIN.LUA`, `OM.LUA`, `USER.LUA`, `CONFIG.JSON`,
`config.txt`. TFTP nie umie wylistować katalogu, więc lista jest w ustawieniach (można ją zmienić globalnie i
osobno dla każdego CLU). Brakujący plik jest pomijany i wymieniony w wyniku.

## Dashboard (graficzny podgląd w vCLU)

Plugin ma własny dashboard **OM: CLU** (strona Dashboardów vCLU, w przeglądarce i w aplikacji). Plugin nie może
sam wystawić strony www, więc całe okno jest zrobione z kafelków dashboardu:

- **Dla każdego CLU:** firmware, ostatnia kopia, ostatnia wykryta zmiana projektu (na żółto), ostatni wynik albo błąd,
  przyciski Kopia teraz, Firmware, Restart CLU (przytrzymaj, wymaga włączonego zapisu).
- **Podgląd:** wybierasz CLU, plik i wersję (najnowsza albo konkretna, z opisem i listą zmienionych plików), potem:
  - **Pokaż plik**: zawartość z numerami linii, stronicowana po 60 linii,
  - **Różnice: poprzednia wersja**: diff z kolorami (zielone `+`, czerwone `-`),
  - **Różnice: CLU teraz**: czyta plik z CLU i porównuje go z wybraną wersją,
  - **Przywróć ten plik na CLU** (przytrzymaj, wymaga włączonego zapisu): z kopią bezpieczeństwa i odczytem kontrolnym.
- **Wersje:** tabela wszystkich kopii (numer, opis, zmienione pliki, rozmiar).
- **Ogólne:** czy zapis jest włączony, czy klucz jest ustawiony, kolejka zadań, zajęta pamięć kopii.

Wybór pliku i wersji jest wspólny dla wszystkich, którzy mają otwarty dashboard. Wgrywania własnego pliku z przeglądarki
dashboard nie obsługuje (do tego `putFile` w module albo `restore`).

## Co potrafi

| Akcja | Co robi |
|---|---|
| `backup` | `req_start_ftp`, odczyt plików TFTP, nowa wersja przy zmianie; bez `clu` wszystkie włączone CLU po kolei |
| `snapshots`, `show`, `prune` | lista wersji, zawartość pliku (tekst) albo suma i rozmiar (binarny), usuwanie najstarszych |
| `diff` | różnice w pliku między dwiema wersjami albo wersją a stanem **na żywo** (domyślnie `OM.LUA`) |
| `restore` | kopia bezpieczeństwa, TFTP put, odczyt kontrolny, opcjonalnie restart; wszystkie pliki albo wybrane |
| `reset` | `req_reset`, jak Object Manager po wysłaniu projektu |
| `info` | firmware CLU (`get(17)`) i czas odpowiedzi |
| `var_get`, `var_set` | zmienne użytkownika CLU (`getVar`, `setVar`) |
| `run` | wyrażenie Lua na CLU (CLU samo dokleja `return`, więc pisz samo wyrażenie) |
| `discover` | `dscvr` broadcast, wymaga klucza rozgłoszeniowego; wynik zawiera Id CLU (`CLU` + numer seryjny) |
| `status`, `job` | stan pluginu; wynik zadania po numerze |

Akcje sieciowe działają w tle, jedno zadanie naraz, i oddają numer zadania: wynik daje `job`. Akcje są dostępne dla
agentów (MCP `vclu_app_action`) i asystentów głosowych; to, co z chmury, nadajesz w module przez `:action(...):remote()`.

**Wykrywanie zmian projektu.** Automatyczna kopia (**Kopia automatyczna co** godzin) porównuje sumy plików z ostatnią
wersją. Gdy ktoś wyśle projekt z Object Managera, plugin zapisuje nową wersję, wpisuje w log, które pliki się zmieniły,
pokazuje to na dashboardzie i wysyła zdarzenie `config_changed` (`clu`, `snapshot`, `files`).

## Dla modułów

```lua
local om = Plugin.getPlugin("@vonxavier/om")
om:backup("Parter", { force = true, label = "przed alarmem" }, function(result, err) print(result and result.snapshot, err) end)
om:putFile("Parter", "OM.LUA", wygenerowany_tekst, { reset = true })   -- wymaga włączonego zapisu
local bytes = om:getFile("Parter", nil, "USER.LUA")                   -- plik z najnowszej kopii
```

Metody: `clus()`, `status()`, `backup`, `restore`, `putFile`, `getFile`, `info`, `reset`, `request`.

## Ograniczenia

- Kopie trzyma magazyn pluginu (limit w ustawieniach, domyślnie 16 MB na wszystkie CLU, 10 wersji na CLU).
  Plugin nie zapisuje plików na dysku; plik z kopii oddaje `getFile`.
- TFTP: plik do 16 MB, dysk podany jako przedrostek (`a:\`); gdy CLU go nie przyjmie, plugin próbuje samej nazwy.
- Ramka do CLU nie może przekraczać 1472 bajtów (dłuższą CLU gubi), dotyczy `run`.
- Wykrywanie i `dscvr` zakładają format odpowiedzi znany z vCLU; na innym firmware może się różnić.
- Plugin nie wysyła projektu z Object Managera i nie czyta samego `.omp`: operuje na plikach z CLU.

## Narzędzie: OM-klucze.html

Pomaga uzupełnić klucz i IV projektu w ustawieniach pluginu. [Pobierz plik](OM-klucze.html), otwórz go na komputerze
(Edge lub Chrome) i przeciągnij projekt `.omp` albo paczkę diagnostyczną. Pokaże klucz i IV oraz listę CLU (Id, nazwa, adres IP)
z przyciskami kopiowania. Działa offline i niczego nie wysyła. Testowane na projekcie `.omp`, na prawdziwej paczce diagnostycznej jeszcze nie.

Kluczy rozgłoszeniowych w projekcie nie ma. Plików `.omp`, paczek i zrzutów z kluczami nie udostępniaj.

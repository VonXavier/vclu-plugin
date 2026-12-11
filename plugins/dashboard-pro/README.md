# Dashboard Pro (@vonxavier/dashboard-pro) 0.1.0

Jeden dashboard dla całego domu w dwóch miejscach naraz:

- **w aplikacji vclu** (telefon, przez chmurę też poza domem): automatyczny dashboard z obiektów vCLU i **edytor prosto w aplikacji** (z pluginu Auto & Edit Dashboard),
- **w przeglądarce** (tablet na ścianie, komputer): strona z kartami, mozaiką pokoi, domem na planie, scenami, harmonogramem i wykresami (z pluginu www dash).

Oba korzystają ze **wspólnych danych**, więc nazwę, sekcję czy ukrycie obiektu ustawiasz raz. Ta instrukcja prowadzi krok po kroku. Nie trzeba umieć programować.

**Spis:** [Instalacja](#instalacja) · [Wspólne dane](#wspólne-dane) · [Przejście ze starych pluginów](#przejście-ze-starych-pluginów) · [Aplikacja](#aplikacja-vclu) · [Strona www](#strona-www-pierwszy-panel) · [Aktualizacja](#aktualizacja) · [Problemy](#coś-nie-działa) · [Ograniczenia](#ograniczenia)

## Zanim zaczniesz

- Działa vCLU **1.13 lub nowsze** i umiesz otworzyć jego panel, zwykle `http://IP-vclu:8080`. Widgety kolor, termostat, grupa rolet i kalendarz w aplikacji potrzebują nowszej wersji vCLU; starsza po prostu ich nie pokaże.
- `IP-vclu` to adres komputera z vCLU, np. `192.168.1.9`. Wszędzie niżej wpisuj swój.
- Strona www jest dla telefonu lub tabletu w tej samej sieci Wi-Fi (albo przez VPN). Aplikacja vclu działa także przez chmurę.

## Instalacja

**Krok 1. Dodaj repozytorium** (tylko za pierwszym razem)

1. W panelu vCLU kliknij po lewej **Plugins**, w ramce **Repositories** kliknij **+**.
2. **Name**: `VonXavier`, **GitHub URL**: `https://github.com/VonXavier/vclu-plugin`, **Add**.

**Krok 2. Zainstaluj**

1. Na liście znajdź **Dashboard Pro** (nie widać? kliknij ⟳), kliknij **Install** i potwierdź.

**Krok 3. Ustawienia**

1. Na karcie **Dashboard Pro** kliknij **⚙**.
2. **Dashboard w aplikacji vclu** i **Strona www**: zostaw oba włączone albo wyłącz to, czego nie używasz.
3. Ustawienia aplikacji: nazwa, widok przez chmurę, PIN widoku i **PIN edytora** (4 cyfry; puste = logowanie do vCLU), słowa wrażliwych obiektów (brama, zamek, alarm…), ukrywanie i tryb tylko do odczytu.
4. Ustawienia strony: **Zabezpieczenie strony www** (bez hasła w sieci lokalnej, login i hasło albo samo hasło lub PIN), **Kod PIN** chroniący wybrane urządzenia, **Port** (zostaw `8081`).
5. Kliknij **Dalej**. W kroku **Dashboardy** wybierz, kto widzi kafelek **Dashboard Pro** na liście Dashboardów (na początek **Zalogowani do panelu**), i kliknij **Dalej**.

**Krok 4. Zapisz moduł. Tego kroku nie pomijaj!**

1. Zobaczysz kod. Nie musisz go czytać ani zmieniać.
2. Kliknij **„Zapisz do modułu i przeładuj”** i potwierdź, dopiero potem **Gotowe**.

> Sam przycisk **Gotowe** niczego nie zapisuje.

**Krok 5. Otwórz**

- **Aplikacja vclu**: zakładka o nazwie z ustawień (domyślnie „Dom”), obok **Zakupy**, własne strony i **Układ** (edytor). W przeglądarce to samo jest pod `http://IP-vclu:8080/d/dashpro`, a edytor pod `/d/dashpro_cfg`.
- **Strona www**: `http://IP-vclu:8081/dashboard/pro`. Na telefonie dodaj ją do ekranu głównego (menu przeglądarki → **Dodaj do ekranu głównego**). Skrót: kafelek **Dashboard Pro** na liście **Dashboards** w panelu vCLU.

## Wspólne dane

Edytor w aplikacji (zakładka **Układ**) steruje tym, co widać **i w aplikacji, i na stronie**. Łączenie idzie po ścieżce obiektu.

| Ustawiasz w edytorze | W aplikacji | Na stronie www |
|---|---|---|
| Nowa nazwa obiektu | nazwa kafla | nazwa karty, listy, wyszukiwarki |
| Sekcja obiektu i nazwa sekcji | sekcje dashboardu | pomieszczenie (Pokój, mozaika, „Zgaś wybrane”, lista dodawania) |
| Ukryty na dashboardzie | brak kafla | brak na listach, w wyszukiwarce i w widokach automatycznych (karty już dodane ręcznie zostają) |
| Kolejność obiektów i sekcji | kolejność kafli | kolejność na listach i w widokach automatycznych |
| Motyw | motyw dashboardu | motyw **„jak w aplikacji”** (⚙ Ekran → Motyw) |
| Zdjęcie domu | zdjęcie na górze | tło widoków ze zdjęciem, które nie mają własnego |
| Kamery Frigate | sekcja Kamery Frigate | **+ Dodaj → Z pluginów → 📷** |
| Pogoda, kalendarz, lista zakupów | sekcje i zakładka | karty **Z pluginów** |
| Słowa wrażliwe, ukryj całkiem, tylko odczyt (⚙ pluginu) | bez chmury, przytrzymanie, odczyt | przytrzymanie, brak obiektu, odczyt |

Układ kart na stronie (widoki, zdjęcia kafelków, plan domu, sceny, harmonogram, wygaszacz) jest własny strony, a strony i edytor Układ w aplikacji są własne aplikacji.

## Przejście ze starych pluginów

Przy pierwszym uruchomieniu modułu Dashboard Pro **sam kopiuje** to, co ustawiłeś wcześniej (stare zapisy zostają nietknięte):

- z **Auto & Edit Dashboard**: nazwy, sekcje, ukrywanie, kolejność, motyw, zdjęcie, kamery, strony,
- z **www dash**: widoki i karty, motyw, sceny, plany, blokadę, zdjęcia widoków, kafelków i wygaszacza, statystyki.

Kopiowanie dzieje się raz i tylko do pustego miejsca. Dashboard Pro ma **własne adresy** (`/dashboard/pro`, `/d/dashpro`), więc może działać obok starych pluginów, a po sprawdzeniu możesz je wyłączyć (**⏸**). Nie włączaj ich ponownie z tymi samymi adresami: zmiany zrobione później w starych pluginach nie wrócą do Dashboard Pro.

## Aplikacja vclu

Zakładki u góry: główna, **własne strony** (do 6), **Zakupy** i **Układ**.

- Obiekty z rejestru vCLU trafiają do sekcji automatycznie: światła i przełączniki, ściemniacze, rolety (od dwóch w sekcji także jeden kafel „Wszystkie rolety”), **kolor** (światła RGB), **termostat** i czujniki.
- Dodatki na głównej: linki **Panel w przeglądarce** i **Wykresy z lat (Grafana)** (działają w domu), **kalendarz** (gdy jest w vCLU), **pogoda** (@vclu/weather), **kamery Frigate** (plugin Frigate) i kamery zarejestrowane w vCLU. Wyłączysz je w **Układ → Wygląd → Dodatki**.
- **Układ** (edytor): wybierz obiekt z listy, potem zmień nazwę, sekcję, ukryj, ustaw rozmiar i ikonę kafla, przenieś na stronę, zmień kolejność. Poprawki zapisują się same. W **Wygląd**: motyw, zdjęcie domu, tapeta, pogoda, zakupy, dodatki.
- Wrażliwe przełączniki (brama, zamek, alarm…) nie są widoczne w aplikacji przez chmurę, a w domu działają po przytrzymaniu.
- Edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU.

## Strona www: pierwszy panel

Pusty widok pokazuje kilka przycisków startowych (pozostałe opisane niżej):

- **✨ Utwórz automatycznie: karta na każde pomieszczenie** (polecane na start): każdy pokój dostaje jedną kartę
  z listą jego urządzeń (po 12 na kartę), dotknięcie wiersza przełącza urządzenie. Potem usuniesz to, czego nie chcesz.
- **▤ Automatycznie: osobne kafelki urządzeń**: jak dawniej, jeden kafelek na urządzenie (z suwakami i wykresami).
- **+ Dodam sam**: zaznaczasz urządzenia z listy.

Masz już panel z poprzedniej wersji? Zostaje bez zmian. Automatyczny widok dodasz tak:
**✏️ Edytuj → Widok → ✨ Utwórz automatycznie**. Powstanie nowy widok obok Twojego.

### Menu i przeciąganie

- Widoki (karty u góry) są zawsze widoczne, gdy masz ich więcej niż jeden. Pod okrągłym znaczkiem **☰** w prawym górnym
  rogu jest pionowa lista: **Szukaj urządzenia**, **Historia**, **Sceny**, **Harmonogram**, **Edytuj ten widok**,
  **Ustawienia widoku**, **Nowy widok** i **Ustawienia panelu**. Dotknij poza listą, a się schowa.
- Edycja widoku (karty, zdjęcie, cofanie) jest oddzielona od ustawień całego panelu (motyw, wygaszacz, PIN) oraz od
  scen i harmonogramu: każde ma swoje okno.
- **📊 Historia** to osobna część portalu: pełny ekran z dashboardem Grafany (wymaga pluginu Historia).
- Wykresy w szczegółach urządzenia są domyślnie z vCLU. W **Ustawieniach panelu** możesz włączyć „Wykresy w szczegółach
  z Grafany” (na tym urządzeniu), a wtedy zamiast nich pojawia się wykres z Grafany.
- **Przeciągnij palcem w lewo lub w prawo**, aby przejść do następnego lub poprzedniego widoku (telefon, tablet).
  Nie działa na suwakach, w ramkach i w trybie edycji. Ukryte na tym urządzeniu widoki są pomijane.

### Obsługa

| Co robisz | Co się dzieje |
|---|---|
| Dotykasz światła lub przełącznika | włącza / wyłącza |
| **Przytrzymujesz** kartę | otwiera szczegóły: historia, wykres, suwaki, kolor |
| Dotykasz czujnika | otwiera szczegóły |
| Dotykasz przełącznika bramy, zamka itp. | nic: trzeba **przytrzymać**, żeby nie otworzyć przypadkiem |
| Dotykasz sceny lub przycisku | uruchamia |

Przytrzymania wymagają obiekty, których nazwa zawiera np. BRAMA, GARA, ALARM, ZAMEK, DRZWI, FURT.
U nich przytrzymanie od razu wykonuje polecenie (nie otwiera szczegółów).

### Układanie po swojemu

Kliknij **✏️ Edytuj**. Na koniec **✔ Gotowe**. Zmiany zapisują się same.

| Przycisk | Do czego |
|---|---|
| **+ Dodaj** | urządzenia, karty dodatkowe, zawartość z pluginów |
| **+ Widok** | nowa zakładka (najwyżej 12), np. „Piętro” |
| **Widok** | nazwa, ikona, układ, pasek podsumowania, usunięcie zakładki |
| **Ekran** | kolory, wielkość, tryb tabletu, kopia zapasowa |
| **↶ Cofnij** | cofa ostatnią zmianę |
| **Zdjęcie** | wgrywa zdjęcie lub rzut domu (tylko w układzie „zdjęcie z obiektami”) |
| **⚙** na karcie | ustawienia tej karty |
| **×** na karcie | usuwa kartę |
| **✥** na karcie | przeciągnij palcem, aby zmienić kolejność (w siatce kart) |
| **◀ ▶** na karcie | przesuwa o jedno miejsce (w siatce kart) |

### Dwa układy widoku

- **Siatka kart**: porządne kafelki w rzędach. Najłatwiejszy.
- **Zdjęcie z obiektami**: wgraj zdjęcie przyciskiem **Zdjęcie**, a potem w trybie edycji przeciągaj karty palcem.

### Przykład: zdjęcie salonu z lampą

1. **✏️ Edytuj → + Widok**, nazwa „Salon”, układ **zdjęcie z obiektami**, **Gotowe**.
2. **Zdjęcie** → wybierz fotografię z telefonu.
3. **+ Dodaj** → zaznacz lampę → **Dodaj zaznaczone**.
4. Przeciągnij kartę na lampę na zdjęciu.
5. **✔ Gotowe**.

### Mozaika pomieszczeń (kafelki ze zdjęciami)

Kafelek na każdy pokój, ze zdjęciem w tle, temperaturą i liczbą zapalonych świateł. **Dotknięcie kafelka zapala
albo gasi wszystkie światła w pokoju.** Zapalony kafelek się rozjaśnia i dostaje złotą ramkę.

1. Urządzenia w vCLU muszą mieć ustawiony pokój (`area`). Bez tego nie ma z czego zrobić kafelków.
2. **✏️ Edytuj → Widok → ▦ Mozaika pomieszczeń**. (W pustym widoku ten sam przycisk jest na ekranie powitalnym.)
   Gdy bieżący widok ma już karty, powstaje nowy widok „Pomieszczenia”.
3. Kafelki od razu działają, jeszcze bez zdjęć (ciemny gradient).
4. Zdjęcie: w trybie **Edytuj** kliknij **⚙** na kafelku → **🖼 Zdjęcie kafelka (wgraj)** → wybierz fotografię.
   Strona zmniejsza ją sama (około 85 kB). **Usuń zdjęcie kafelka** je kasuje.
5. **✔ Gotowe**. Najlepiej wygląda z motywem **Ekran → Motyw → szkło**.

Zwykłą kartę **Pokój** też zamienisz w taki kafelek: **⚙ → Kafelek w stylu mozaiki**.
Zdjęć kafelków może być najwyżej 40 w całym panelu.

### Dom na planie (strefy pokoi)

Plan lub przekrój domu (może to być wygenerowana grafika albo zdjęcie rzutu), a na nim prostokątne **strefy
pokoi**. Strefa, w której świeci się światło, rozświetla się na złoto. Dotknięcie strefy zapala albo gasi
światła w tym pokoju.

1. Najpierw **✏️ Edytuj → Widok → 🏡 Dom na planie: strefy pokoi**. Powstaje widok „Dom na planie” ze strefami
   rozłożonymi równo na ekranie, po jednej na pokój.
2. Wgraj plan domu przyciskiem **Zdjęcie** (w górnym pasku w trybie edycji).
3. Przeciągnij każdą strefę na właściwy pokój. Fioletowy róg **⤡** zmienia jej szerokość i wysokość.
4. **⚙** na strefie: nazwa, kolor poświaty, wielkość tekstu, godziny pokazywania.
5. Lampy, rolety i czujniki w pokojach dodasz jak zwykle: **+ Dodaj**, potem przeciągnij kartę na plan.
   Kształt **poświata** daje świecącą lampę w konkretnym miejscu.
6. **✔ Gotowe**.

Gdy zdjęcie planu nie mieści się na ekranie, zmniejsz **Ekran → Rozmiar kart**.

### Karty dodatkowe (**+ Dodaj → Karty dodatkowe**)

| Karta | Co daje |
|---|---|
| Nagłówek sekcji | napis na całą szerokość, np. „Kuchnia” |
| Lista urządzeń | kilka urządzeń w jednej karcie (zaznaczasz je w ⚙) |
| Pokój | temperatura i wilgotność pokoju, przyciski **Zapal** i **Zgaś**; może być kafelkiem ze zdjęciem albo strefą na planie (niżej) |
| Zegar i data | zegar |
| Zgaś światła | gasi światła, które są w tym widoku |
| Zgaś wybrane | lista świateł pogrupowana w pokoje: zaznaczasz cały pokój lub pojedyncze światła, obok przycisk **Zgaś wybrane (liczba)**. „Zaznacz włączone” zaznacza świecące, „Wyczyść” odznacza. W **⚙** karty możesz ograniczyć listę do wybranych świateł |
| Przycisk do widoku | przejście do innej zakładki |
| Notatka | własny tekst |
| Obraz / kamera, Strona WWW | z podanego adresu `http://...` |

„Pokój” działa, gdy urządzenia w vCLU mają ustawiony obszar (`area`).

### Ustawienia karty (⚙)

Nazwa, ikona, kolor, przezroczystość, kształt (kafelek, koło, plakietka, sama ikona), wielkość oraz:

- **Rodzaj karty**: wykres historii, wskaźnik, suwak, przyciski **− +** albo kolory (zależnie od urządzenia).
- **Zabezpieczenie urządzenia**: potwierdzenie albo PIN (opis niżej).
- **Czerwona / niebieska ramka**: np. czerwona, gdy temperatura powyżej 26.
- **Pokazuj kartę**: np. tylko gdy włączone. Po wybraniu pojawia się **…patrząc na**, czyli
  możesz pokazać kartę zależnie od **innego** urządzenia.
- **Przenieś do widoku**, **Powiel**, **Wygląd dla wszystkich**.

**Pasek podsumowania** (w **Widok**) pokazuje u góry: ile świateł świeci (dotknij, żeby zgasić wszystkie),
średnią temperaturę, otwarte rolety i wykryty ruch w całym domu.

### Suwaki na wszystkich kafelkach

**✏️ Edytuj → Widok → Suwaki na kafelkach**. Ściemniacze, liczby i rolety z pozycją dostaną suwak od razu na kafelku.

### Potwierdzenie i PIN

Np. żeby dziecko nie otworzyło bramy z tabletu na ścianie.

1. Dla PIN-u: **Plugins → Dashboard Pro → ⚙**, wpisz **Kod PIN** (4–8 cyfr), przejdź kreator do końca i zapisz moduł.
2. Na stronie: **✏️ Edytuj**, **⚙** na karcie urządzenia → **Zabezpieczenie urządzenia**.
3. Wybierz **pytaj o potwierdzenie** albo **wymagaj PIN**.

Działa na urządzenie, więc obowiązuje na wszystkich kartach i ekranach. PIN sprawdza vCLU (nie sama strona);
zdjęcie ochrony też wymaga PIN-u, a po 5 błędach jest minuta przerwy. Takie urządzenia są pomijane przez
„Zgaś światła” i przyciski pokoju. Zapomniany PIN: wpisz nowy w **⚙** pluginu.
PIN działa tylko na tej stronie, nie w panelu ani aplikacji vCLU.

### Więcej możliwości

| Chcesz | Gdzie |
|---|---|
| Szersza karta, stała liczba kolumn | **⚙ → Szerokość**; **Widok → Kolumny** |
| Motyw jasny w dzień jak w telefonie | **Ekran → Motyw → jak w telefonie** |
| Własne plakietki u góry | **Widok → Pasek podsumowania** i **Plakietki w pasku** |
| Lampa „świeci” na rzucie domu | widok ze zdjęciem, **⚙ → Kształt → poświata** |
| Pokrętło termostatu lub liczby | **⚙ → Rodzaj karty → pokrętło** |
| Wyłączenie za jakiś czas | przytrzymaj kartę → **Wyłącz za** |
| Znaleźć urządzenie | **🔍** u góry |
| Często używane w jednym miejscu | **+ Dodaj → Karty dodatkowe → Najczęściej używane** |
| Kilka czujników na wykresie | **Karty dodatkowe → Wykres kilku czujników**, potem zaznacz do 4 |
| Min, średnia, max | przytrzymaj czujnik |
| Zużycie energii | karta licznika energii, **⚙ → Rodzaj karty → zużycie energii** |
| Co i kiedy się zmieniło | **Karty dodatkowe → Dziennik zmian** |
| Napis z żywą wartością | karta **Notatka**, **⚙ → Wstaw wartość** |
| Duży alarm na ekranie | **⚙ → Alarm na ekranie** |
| Karta tylko w wybranych godzinach lub na telefonie | **⚙ → Tylko od/do godziny**, **Tylko na ekranie** |
| Ciemniej w nocy | **Ekran → Przyciemnij w nocy** (to urządzenie) |
| Inny widok startowy na każdym urządzeniu | **Ekran → Widok startowy** |

Warto wiedzieć:

- **Pokrętło termostatu** działa tylko dla termostatu udostępnionego w vCLU jako `climate` (`expose`).
  Nie przełącza trybów grzanie/chłodzenie.
- **Wykresy i dziennik** sięgają około doby, bo tyle vCLU daje modułom.
- **Dni i zużycie energii** moduł liczy sam co 10 minut, od chwili zapisania, przez 14 dni,
  dla najwyżej 20 urządzeń leżących na kartach. Pierwsze wyniki po kilku minutach.
- **Alarm** widać tylko na otwartej stronie. Powiadomienie na telefon ustaw w module vCLU.
- **Przyciemnienie** to ciemna warstwa na stronie, nie jasność ekranu. Jasność i niewygaszanie ekranu
  ustaw w tablecie lub w aplikacji typu Fully Kiosk.
- **Godziny wschodu i zachodu słońca**: strona ich nie zna. Obejście: przełącznik w vCLU ustawiany z
  Calendar i warunek **Pokazuj kartę** patrzący na niego.
- **Wyłącz za** nie dotyczy zamków i bram.

### Sceny i harmonogram

**✏️ Edytuj → ⏱ Sceny i plany**.

**Scena** to kilka urządzeń ustawianych jednym dotknięciem:

1. Ustaw światła i włączniki tak, jak mają być.
2. Rozwiń **+ Nowa scena**, wpisz nazwę, np. „Kino”, zaznacz urządzenia.
3. **Zapisz obecny stan jako scenę**. Ta sama nazwa zastępuje starą scenę.
4. Kartę dodasz przez **+ Dodaj → Karty dodatkowe → Scena**, potem **⚙ → Scena**.

**Harmonogram** włącza lub wyłącza o godzinie: rozwiń **+ Nowy plan**, wybierz urządzenie albo scenę,
godzinę i dni, kliknij **Dodaj plan**. **⏸** wstrzymuje, **🗑** usuwa.

- Nad planami widać **Godzina w vCLU**. Jeśli różni się od Twojej, dopisz w vCLU jako pierwszą linię pliku
  `modules/init.lua`: `datetime.setTimezone("Europe/Warsaw")` i przeładuj vCLU.
- Liczy vCLU, więc działa przy zamkniętej stronie. Gdy vCLU o tej godzinie nie działa, plan przepada.
- Sceny i plany obejmują tylko włączniki, światła, ściemniacze i wentylatory. Zamków, bram, rolet i
  urządzeń z PIN-em nie ruszają.
- Nie zastępują automatyki vCLU; do warunków (np. zachód słońca) użyj modułu lub Calendar.

### Blokada edycji i tablet

| Chcesz | Gdzie |
|---|---|
| Edycja tylko po PIN-ie | **✏️ Edytuj → Ekran → Blokada edycji PIN-em** (wymaga **Kodu PIN** w ⚙ pluginu) |
| Włączyć coś na chwilę | przytrzymaj wyłączone urządzenie → **Włącz na** |
| Widoki zmieniające się same | **Ekran → Zmieniaj widoki co** (po 30 s bez dotykania) |
| Ukryć widok na tym urządzeniu | **Ekran → Widoki na tym urządzeniu** |
| Dźwięk przy alarmie | **Ekran → Dźwięk i wibracja alarmu** (przeglądarka zagra dopiero po dotknięciu strony) |
| Skopiować lub przesunąć widok | **✏️ Edytuj → Widok** |

Blokada chroni układ, zdjęcia, sceny i plany. Sterowanie urządzeniami i uruchamianie scen działa bez PIN-u.
Zapomniany PIN: wpisz nowy w **⚙** pluginu.

### Wykresy na lata: plugin Historia

Karty strony pamiętają około doby. Wykresy z miesięcy i lat daje osobny plugin **Historia**
([instrukcja](../historia/README.md)): jedna komenda na serwerze stawia InfluxDB i Grafanę, a plugin wysyła
do bazy pomiary urządzeń. Po jego zainstalowaniu w Dashboard Pro pojawia się:

- **📊 Historia (Grafana)** w szczegółach urządzenia (przytrzymaj kartę): otwiera wykres tego urządzenia
  z całej historii,
- karta **Wykres Grafany** (**✏️ Edytuj → + Dodaj → Karty dodatkowe**): w Grafanie menu panelu → **Share → Link**,
  skopiuj, w karcie **⚙** wklej link i wybierz zakres czasu,
- karta **Status Historii** i wiersz „Historia: wysłano …” w **✏️ Edytuj → Ekran**.

Adres Grafany bierze się z pluginu Historia. W **⚙ → Adres Grafany** możesz wpisać inny.

### Zawartość z pluginów

**✏️ Edytuj → + Dodaj → Z pluginów**. Widać tam tylko to, co masz zainstalowane i skonfigurowane.

| Chcesz | Zrób najpierw w vCLU |
|---|---|
| Pogodę | zainstaluj i skonfiguruj plugin pogody **@vclu/weather** |
| Listę zakupów | zainstaluj plugin **Lista zakupów** |
| Kalendarz | utwórz kalendarz w vCLU |
| Dashboard dowolnego pluginu | w jego **⚙** przejdź krok **Dashboardy** i zapisz moduł |
| Urządzenia pluginu (Shelly, BleBox…) | nic: są w zakładce **Moje urządzenia** |

### Cała strona dashboardu pluginu w karcie

Przykład z Listą zakupów:

1. **Plugins** → karta **Lista zakupów** → **⚙** → krok **Dashboardy**.
2. **Kto może otworzyć**: wybierz np. **Zalogowani do panelu** albo **Z kodem PIN**.
3. W kroku **Kod** kliknij **„Zapisz do modułu i przeładuj”**.
4. W Dashboard Pro: **+ Dodaj → Z pluginów → 🧩 Zakupy**.

Karta ładuje stronę z panelu vCLU (port 8080; inny port wpiszesz w **⚙** karty). Jeśli pokazuje logowanie,
zaloguj się w niej do panelu vCLU. Dotyczy to też dashboardów, które sam napisałeś w modułach.

### Tablet na ścianie

W **✏️ Edytuj → Ekran**:

1. **Ukryj pasek**: panel zajmuje cały ekran, a znaczek menu zostaje półprzezroczysty.
2. **Wygaszacz po**: np. 5 minut.
   - **Wygaszacz pokazuje**: sam zegar, zegar i pogodę (potrzebny plugin pogody) albo także zdjęcia.
   - **🖼 Wgraj zdjęcia wygaszacza**: do 10 naraz (nowe zastępują stare), zmieniają się co 15 sekund.
   - **▶ Pokaż wygaszacz teraz**: podgląd. Dotknięcie zamyka.
3. **Powrót do 1. widoku po**: np. 30 sekund.
4. **Pełny ekran**.

Te ustawienia i rozmiar kart dotyczą **tylko tego urządzenia**. Motyw jest wspólny.
Aby urządzenie zawsze otwierało np. drugi widok, dopisz na końcu adresu `#2`.

### Kopia zapasowa

**Ekran → ⬇ Pobierz kopię układu** zapisuje plik na urządzeniu. **⬆ Wczytaj kopię układu** przywraca go.
Zdjęcia nie są w kopii: zachowaj je osobno.

### Aktualizacja

Sama aktualizacja pluginu **nie zmienia strony**. Wykonaj po kolei wszystkie kroki:

1. **Plugins** → na karcie **Dashboard Pro** kliknij **⬆** (Update).
2. Na tej samej karcie kliknij **⏸** (Disable).
3. Kliknij **▶** (Enable). Dzięki temu vCLU naprawdę wczyta nową wersję.
4. Kliknij **⚙** → **Dalej** (w kroku **Dashboardy** jeszcze raz **Dalej**).
5. Kliknij **„Zapisz do modułu i przeładuj”**.
6. Odśwież stronę panelu.

**Sprawdź:** **✏️ Edytuj → Ekran**, na dole jest „wersja strony”. Ma być taka jak wersja pluginu.

Nie musisz usuwać pluginu. Układ i zdjęcia zostają.

### Coś nie działa?

| Objaw | Co zrobić |
|---|---|
| Kafelek pokazuje „brak adresu” | zapisz moduł (krok 4) albo wpisz **Adres vCLU** w **⚙** |
| **Handler not found** | moduł nie jest zapisany: **⚙** → **Dalej** → **„Zapisz do modułu i przeładuj”** |
| Kreator pisze **„Bez zmian względem pliku”**, a strona jest stara | zrób kroki 2 i 3 z [Aktualizacji](#aktualizacja) (⏸, potem ▶) |
| Strona w ogóle się nie otwiera | sprawdź adres i port `8081`, czy telefon jest w tej sieci lub VPN |
| Ciągle pyta o hasło | login i hasło: min. 8 znaków, samo hasło lub PIN: min. 4; popraw w **⚙**. Po 20 błędnych próbach w ciągu minuty strona zamyka się na minutę |
| **Brak połączenia z vCLU** | vCLU jest wyłączone, przeładowuje się albo straciłeś Wi-Fi |
| Brak urządzeń na liście | urządzenia muszą być udostępnione w vCLU (np. `exposeRegistry()` w module) |
| Nie da się sterować urządzeniem | jest tylko do odczytu albo wymaga PIN-u w vCLU |
| „brak historii” | vCLU nie ma jeszcze zapisanych zmian tego urządzenia |
| Karta dashboardu jest pusta | sprawdź, czy panel vCLU działa na porcie 8080 i czy dashboard ma przyznany dostęp |
| Żółty pasek o wersji | wykonaj kroki z [Aktualizacji](#aktualizacja) |

Miałeś wcześniej ręczny moduł `modules/www.lua`? Usuń z `modules/init.lua` linię `require("www")`.

### Bezpieczeństwo

- To zwykłe HTTP: używaj tylko w domu lub przez VPN. Zabezpieczenie jest opcjonalne (domyślnie wyłączone), bo strona działa w sieci lokalnej. Jeśli ktoś ma dostęp do Twojego Wi-Fi (goście, nieznane urządzenia), ustaw hasło. **Nie wystawiaj portu do internetu.**
- Bez zabezpieczenia (albo po podaniu hasła) każdy w sieci steruje wszystkim, co widać. Profile dostępu vCLU nie są tu stosowane.
- Urządzenia z PIN-em lub tylko do odczytu nie dają się sterować.
- W kartach „Strona WWW” i „Obraz” podawaj tylko zaufane adresy.

## Ograniczenia

- **Nie sprawdzony na żywym vCLU.** Składanie modułu, wszystkie dashboardy, trasy strony, wspólne dane i przejmowanie starych zapisów przeszły test na atrapie vCLU, ale nie na sprzęcie. Widgety z nowszych wersji vCLU (kolor, termostat, grupa rolet, kalendarz) są w aplikacji zabezpieczone: gdy któryś nie zadziała, reszta dashboardu zostaje, a w logu pojawia się ostrzeżenie.
- Wspólne dane łączą obiekty po ścieżce. Obiekt, który ma w rejestrze inną ścieżkę niż w udostępnionych (`expose`), nie dostanie nazwy ani sekcji ze strony drugiej.
- Edycja wspólnych danych jest w aplikacji (też w przeglądarce pod `/d/dashpro_cfg`). Na stronie edytujesz tylko jej własny układ kart.
- vCLU ma **jeden serwer HTTP**, więc strona używa portu, który on już ma (zwykle `8081`). Ustawienie portu zmienia go tylko, gdy serwer jeszcze nie działa.
- Strona nie działa przez chmurę vCLU. Link i obrazy z kamer w aplikacji działają w domu.
- Zdjęcie domu z edytora jest adresem URL, więc strona pokazuje je tylko tam, gdzie widok nie ma własnego wgranego zdjęcia.
- Strony aplikacji są stałą pulą 6 zakładek, a wybrany w edytorze obiekt jest wspólny dla wszystkich.
- Pozostałe ograniczenia strony: brak mapy, odtwarzaczy muzyki i panelu alarmu; zdjęć kafelków najwyżej 40.

## Zmiany

- 0.1.0: pierwsza wersja. Łączy www dash 0.20.1 i Auto & Edit Dashboard 0.4.0 w jednym pluginie na wspólnych danych: nazwy, sekcje, ukrywanie, kolejność, motyw „jak w aplikacji”, zdjęcie domu i kamery Frigate widać i w aplikacji, i na stronie. Nowe w aplikacji: kolor RGB, termostat, grupa rolet, kalendarz, linki do strony i Grafany, kamery Frigate. Jednorazowe przejęcie zapisów z obu starych pluginów. Własne adresy (`/dashboard/pro`, `/d/dashpro`), więc działa obok nich.

# www dash (@vonxavier/www-dash) 0.21.1

Twój własny panel domu w przeglądarce: na telefonie, tablecie na ścianie albo komputerze.
Ta instrukcja prowadzi krok po kroku. Nie trzeba umieć programować.

**Spis:** [Instalacja](#instalacja) · [Pierwszy panel](#pierwszy-panel) · [Obsługa](#obsługa) ·
[Układanie](#układanie-po-swojemu) · [Pluginy](#zawartość-z-pluginów) · [Tablet](#tablet-na-ścianie) ·
[Aktualizacja](#aktualizacja) · [Problemy](#coś-nie-działa)

## Nowe w 0.21.1

- Pole kreatora **Port strony** jest teraz wymagane (wpisz np. `8081`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Zanim zaczniesz

- Działa vCLU **1.13 lub nowsze** i umiesz otworzyć jego panel, zwykle `http://IP-vclu:8080`.
- `IP-vclu` to adres komputera z vCLU, np. `192.168.1.9`. Wszędzie niżej wpisuj swój.
- Telefon lub tablet jest w tej samej sieci Wi-Fi (albo połączony przez VPN).

## Instalacja

**Krok 1. Dodaj repozytorium** (tylko za pierwszym razem)

1. W panelu vCLU kliknij po lewej **Plugins**.
2. W ramce **Repositories** kliknij przycisk **+**.
3. **Name**: wpisz `VonXavier`.
4. **GitHub URL**: wklej `https://github.com/VonXavier/vclu-plugin`.
5. Kliknij **Add**.

**Krok 2. Zainstaluj**

1. Na liście dostępnych pluginów znajdź **www dash** (nie widać? kliknij ikonę odświeżania ⟳).
2. Kliknij **Install** i potwierdź.

**Krok 3. Ustawienia (w tym zabezpieczenie strony)**

1. Przejdź do zainstalowanych pluginów. Na karcie **www dash** kliknij **⚙**.
2. **Zabezpieczenie strony**: wybierz jedno.
   - **Bez hasła (sieć lokalna)**: domyślne. Strona otwiera się bez pytania. Działa tylko w Twojej sieci domowej,
     więc to bezpieczne, dopóki nie wystawisz portu do internetu.
   - **Login i hasło**: przeglądarka zapyta o nazwę użytkownika (np. `dom`, bez dwukropka) i hasło (min. 8 znaków).
   - **Samo hasło lub PIN**: przeglądarka zapyta o hasło, a login może być dowolny lub pusty. Wystarczą 4 znaki,
     np. PIN `1234`.
3. **Nazwa użytkownika** i **Hasło lub PIN**: wypełnij zgodnie z wybranym zabezpieczeniem. Przy „Bez hasła” zostaw
   puste. Hasło wymyśl **nowe** i zapamiętaj.
4. **Kod PIN (opcjonalnie)**: 4–8 cyfr, jeśli chcesz chronić np. bramę. Można dodać później.
5. **Port strony**: zostaw `8081`.
6. **Adres vCLU**: zostaw puste, vCLU wykryje swój adres sam.
7. Kliknij **Dalej**.
8. Krok **Dashboardy**: tu decydujesz, kto widzi kafelek **www dash** na liście Dashboardów.
   Na początek wybierz **Zalogowani do panelu** i kliknij **Dalej**.

**Krok 4. Zapisz moduł. Tego kroku nie pomijaj!**

1. Zobaczysz kod. Nie musisz go czytać ze zrozumieniem ani nic w nim zmieniać.
2. Kliknij **„Zapisz do modułu i przeładuj”** i potwierdź.
3. Dopiero potem kliknij **Gotowe**.

> Sam przycisk **Gotowe** niczego nie zapisuje i strona nie powstanie.

**Krok 5. Otwórz panel**

1. W przeglądarce wpisz `http://IP-vclu:8081/dashboard/www` (np. `http://192.168.1.9:8081/dashboard/www`).
2. Jeśli ustawiłeś zabezpieczenie, podaj dane z kroku 3 (bez zabezpieczenia strona otworzy się od razu).
3. Na telefonie dodaj stronę do ekranu głównego (menu przeglądarki → **Dodaj do ekranu głównego**).

**Krok 6 (wygodny skrót). Otwieranie z listy Dashboardów**

1. W panelu vCLU kliknij po lewej **Dashboards** i otwórz **www dash**.
2. Dotknij kafelka **Otwórz panel**. Strona otworzy się w nowej karcie i zapyta o hasło z kroku 3, jeśli je ustawiłeś.

Nie trzeba pamiętać adresu. Kafelek działa tylko w domu (lub przez VPN), nie przez chmurę.
Otwiera zły adres (np. łączysz się przez VPN)? Wpisz właściwy w **⚙ → Adres vCLU**, potem
**Dalej → Dalej → „Zapisz do modułu i przeładuj”**.

## Pierwszy panel

Pusty widok pokazuje kilka przycisków startowych (pozostałe opisane niżej):

- **✨ Utwórz automatycznie: karta na każde pomieszczenie** (polecane na start): każdy pokój dostaje jedną kartę
  z listą jego urządzeń (po 12 na kartę), dotknięcie wiersza przełącza urządzenie. Potem usuniesz to, czego nie chcesz.
- **▤ Automatycznie: osobne kafelki urządzeń**: jak dawniej, jeden kafelek na urządzenie (z suwakami i wykresami).
- **+ Dodam sam**: zaznaczasz urządzenia z listy.

Masz już panel z poprzedniej wersji? Zostaje bez zmian. Automatyczny widok dodasz tak:
**✏️ Edytuj → Widok → ✨ Utwórz automatycznie**. Powstanie nowy widok obok Twojego.

## Menu i przeciąganie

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

## Obsługa

| Co robisz | Co się dzieje |
|---|---|
| Dotykasz światła lub przełącznika | włącza / wyłącza |
| **Przytrzymujesz** kartę | otwiera szczegóły: historia, wykres, suwaki, kolor |
| Dotykasz czujnika | otwiera szczegóły |
| Dotykasz przełącznika bramy, zamka itp. | nic: trzeba **przytrzymać**, żeby nie otworzyć przypadkiem |
| Dotykasz sceny lub przycisku | uruchamia |

Przytrzymania wymagają obiekty, których nazwa zawiera np. BRAMA, GARA, ALARM, ZAMEK, DRZWI, FURT.
U nich przytrzymanie od razu wykonuje polecenie (nie otwiera szczegółów).

## Układanie po swojemu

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

1. Dla PIN-u: **Plugins → www dash → ⚙**, wpisz **Kod PIN** (4–8 cyfr), przejdź kreator do końca i zapisz moduł.
2. Na stronie: **✏️ Edytuj**, **⚙** na karcie urządzenia → **Zabezpieczenie urządzenia**.
3. Wybierz **pytaj o potwierdzenie** albo **wymagaj PIN**.

Działa na urządzenie, więc obowiązuje na wszystkich kartach i ekranach. PIN sprawdza vCLU (nie sama strona);
zdjęcie ochrony też wymaga PIN-u, a po 5 błędach jest minuta przerwy. Takie urządzenia są pomijane przez
„Zgaś światła” i przyciski pokoju. Zapomniany PIN: wpisz nowy w **⚙** pluginu.
PIN działa tylko na tej stronie, nie w panelu ani aplikacji vCLU.

## Więcej możliwości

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

## Sceny i harmonogram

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

## Blokada edycji i tablet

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

## Wykresy na lata: plugin Historia

Karty www dash pamiętają około doby. Wykresy z miesięcy i lat daje osobny plugin **Historia**
([instrukcja](../historia/README.md)): jedna komenda na serwerze stawia InfluxDB i Grafanę, a plugin wysyła
do bazy pomiary urządzeń. Po jego zainstalowaniu w www dash pojawia się:

- **📊 Historia (Grafana)** w szczegółach urządzenia (przytrzymaj kartę): otwiera wykres tego urządzenia
  z całej historii,
- karta **Wykres Grafany** (**✏️ Edytuj → + Dodaj → Karty dodatkowe**): w Grafanie menu panelu → **Share → Link**,
  skopiuj, w karcie **⚙** wklej link i wybierz zakres czasu,
- karta **Status Historii** i wiersz „Historia: wysłano …” w **✏️ Edytuj → Ekran**.

Adres Grafany bierze się z pluginu Historia. W **⚙ → Adres Grafany** możesz wpisać inny.

## Zawartość z pluginów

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
4. W www dash: **+ Dodaj → Z pluginów → 🧩 Zakupy**.

Karta ładuje stronę z panelu vCLU (port 8080; inny port wpiszesz w **⚙** karty). Jeśli pokazuje logowanie,
zaloguj się w niej do panelu vCLU. Dotyczy to też dashboardów, które sam napisałeś w modułach.

## Tablet na ścianie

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

## Kopia zapasowa

**Ekran → ⬇ Pobierz kopię układu** zapisuje plik na urządzeniu. **⬆ Wczytaj kopię układu** przywraca go.
Zdjęcia nie są w kopii: zachowaj je osobno.

## Aktualizacja

Sama aktualizacja pluginu **nie zmienia strony**. Wykonaj po kolei wszystkie kroki:

1. **Plugins** → na karcie **www dash** kliknij **⬆** (Update).
2. Na tej samej karcie kliknij **⏸** (Disable).
3. Kliknij **▶** (Enable). Dzięki temu vCLU naprawdę wczyta nową wersję.
4. Kliknij **⚙** → **Dalej** (w kroku **Dashboardy** jeszcze raz **Dalej**).
5. Kliknij **„Zapisz do modułu i przeładuj”**.
6. Odśwież stronę panelu.

**Sprawdź:** **✏️ Edytuj → Ekran**, na dole jest „wersja strony”. Ma być taka jak wersja pluginu.

Nie musisz usuwać pluginu. Układ i zdjęcia zostają.

## Coś nie działa?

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

## Bezpieczeństwo

- To zwykłe HTTP: używaj tylko w domu lub przez VPN. Zabezpieczenie jest opcjonalne (domyślnie wyłączone), bo strona działa w sieci lokalnej. Jeśli ktoś ma dostęp do Twojego Wi-Fi (goście, nieznane urządzenia), ustaw hasło. **Nie wystawiaj portu do internetu.**
- Bez zabezpieczenia (albo po podaniu hasła) każdy w sieci steruje wszystkim, co widać. Profile dostępu vCLU nie są tu stosowane.
- Urządzenia z PIN-em lub tylko do odczytu nie dają się sterować.
- W kartach „Strona WWW” i „Obraz” podawaj tylko zaufane adresy.

## Ograniczenia

- Testowane na atrapie vCLU, nie na żywym sprzęcie. Pogoda, kalendarz, dashboardy pluginów w karcie,
  kolor, rolety i termostat mogą wymagać poprawek.
- Strona nie działa przez chmurę vCLU ani w aplikacji vclu.
- Brak mapy, odtwarzaczy muzyki i panelu alarmu.
- Zmiana portu może wymagać restartu vCLU.
- Zdjęć kafelków jest najwyżej 40, a każde jest zmniejszane do około 230 kB (pamięć vCLU jest ograniczona). Zdjęcie widoku i wygaszacza ma do około 430 kB (do 1920 px szerokości).

## Zmiany

- 0.21.0: panel boczny **na całą wysokość strony**. ⚙ Widok → „Panel na całą wysokość strony” przykleja panel do lewej krawędzi od góry do dołu; ma własne przewijanie, a pasek zakładek przesuwa się obok. W trybie edycji na dole panelu jest przycisk **+ Przycisk**: otwiera listę dodawania, a wszystko, co dodasz, od razu ląduje w panelu. Na przyciski „zgaś światło” i „św. kuchnia” użyj kart **Zgaś światła** i **Zgaś wybrane** albo sceny (Karty dodatkowe), a włącznik kuchni dodaj z „Moje urządzenia”. Na wąskim ekranie (do 640 px) panel nadal wchodzi nad kafelki.
- 0.20.1: poprawiony panel boczny. Informacje (zegar, powitanie, podsumowanie, pogoda) układają się w jednej kolumnie zamiast w wąskim rzędzie z pionowym zegarem. Panel zaczyna się pod paskiem zakładek i przewija się razem ze stroną, a nie zakrywa nagłówka. W motywie „panel” kafelki pokoi ze zdjęciem nie mają już rozmytego cienia tekstu ani zdjęcia w tle, więc napisy są czytelne.
- 0.20.0: wyższe limity. Widoków do 12 (było 6), kart w widoku do 250 (było 100), zdjęć kafelków do 40 (było 12), zdjęć wygaszacza do 10 (było 5), scen do 40, planów do 60, urządzeń w scenie do 60, kafelków pokoi w mozaice do 80. Zdjęcia są zmniejszane łagodniej: widok i wygaszacz do 1920 px i ok. 430 kB, kafelek do 960 px i ok. 230 kB. Układ może ważyć do 600 kB. Jeśli vCLU zacznie odrzucać zapis (mało pamięci pluginu), zmniejsz liczbę zdjęć.
- 0.19.0: **panel boczny jest teraz ustawieniem widoku**, działa w każdym motywie i w widokach typu siatka. ⚙ Widok → „Panel boczny” włącza go, a „Ustawienia panelu bocznego” wybierają, co pokazuje (zegar i data, powitanie, co jest włączone, pogoda, najbliższe wydarzenie). Dowolną kartę przenosisz do panelu w trybie edycji przyciskiem ⇥ (⇤ zwraca ją do siatki) albo w ⚙ karty (pole „W panelu bocznym”). Karta „Panel boczny” z 0.17.0 zniknęła z listy dodawania; już dodane nadal działają. „Mozaika pomieszczeń” w motywie „panel” włącza panel boczny w widoku.
- 0.18.0: w motywie „panel” okno szczegółów (przytrzymanie kafelka) jest wyśrodkowanym, rozmytym oknem w dwóch kolumnach: po lewej duży stan, pasek poziomu (jasność, pozycja, wartość), przyciski i suwak, po prawej wykres i historia. Na wąskim ekranie wysuwa się z dołu.
- 0.17.0: motyw **„panel”** (⚙ → Motyw → panel): grafitowe tło, ciemne kafelki, które po włączeniu robią się jasne, duże nagłówki sekcji i dolny pasek przycisków. Nowa karta **Panel boczny** (Dodaj → Karty dodatkowe): zegar, data, powitanie zależne od pory dnia, zdanie „2 światła i 1 urządzenie jest włączonych”, pogoda i najbliższe wydarzenie. „Mozaika pomieszczeń” przy tym motywie sama dodaje panel boczny. Przy ekranie węższym niż 760 px panel boczny wchodzi nad kafelki.
- 0.16.0: nowa karta „Zgaś wybrane”: wybierasz pokoje i/lub pojedyncze światła z listy i gasisz je jednym przyciskiem.
- 0.15.0: w ustawieniach pluginu wybór zabezpieczenia strony: bez hasła (domyślnie), login i hasło albo samo hasło/PIN. Po 20 błędnych próbach w minucie strona zamyka się na minutę. Instalacje sprzed 0.15.0 z ustawionym hasłem zostają przy loginie i haśle, dopóki nie zapiszesz ustawień od nowa (w ⚙ wybór pokaże się wtedy domyślnie jako „Bez hasła”, więc przy zapisie wybierz właściwy).
- 0.14.1: opcje automatyczne (karta na pomieszczenie, osobne kafelki, mozaika, dom na planie) przeniesione z ustawień widoku do osobnej pozycji w menu ☰: „✨ Widoki automatyczne”.
- 0.14.0: nowe menu: pionowa lista pod ☰ (tylko edycja i ustawienia), widoki zawsze na wierzchu; ustawienia panelu, edycja widoku, sceny i harmonogram w osobnych oknach; osobna strona Historia; wykresy z Grafany w szczegółach jako opcja panelu (zniknęły dwa przyciski z okna szczegółów).
- 0.13.1: w ustawieniach ekranu (✏️ Edytuj → Ekran) można wyłączyć komunikat o nowej wersji pluginu; ustawienie dotyczy tylko tego urządzenia.
- 0.13.0: wykres z Grafany przy dowolnym obiekcie liczbowym: w ustawieniach karty (⚙) zaznacz „Wykres z Historii (Grafana) na karcie” (wymaga pluginu Historia), a w szczegółach urządzenia przycisk „📈 Wykres z Grafany tutaj” podmienia wbudowany wykres. Kliknięcie poza otwartym panelem ustawień zamyka go, a zmiany zostają zapisane.
- 0.12.0: wykresy na lata przeniesione do osobnego pluginu Historia (www dash tylko je pokazuje: przycisk
  Historia w szczegółach, karta Status Historii). Z ustawień zniknęły pola InfluxDB.
- 0.11.0: przeciąganie palcem między widokami, okrągły znaczek menu, automatyczny widok z kartą na pomieszczenie, eksport pomiarów do InfluxDB (plugin InfluxDB Metrics), karta Wykres Grafany, karta Status InfluxDB.
- 0.10.0: mozaika pomieszczeń (kafelki pokoi ze zdjęciami, dotyk przełącza światła), dom na planie (strefy
  pokoi, które świecą, z przeciąganiem i zmianą rozmiaru), motyw „szkło”.
- 0.9.0: sceny, harmonogram, blokada edycji PIN-em, włącz na czas, zmiana widoków, ukrywanie i kopiowanie
  widoków, dźwięk alarmu, większy rozmiar kart.
- 0.8.0: kolumny i szerokość kart, motyw automatyczny, własne plakietki, poświata, pokrętło, wyłączanie z
  opóźnieniem, wyszukiwarka, najczęściej używane, wykres wielu czujników, statystyki i energia, dziennik,
  wartości w notatkach, alarm na ekranie, godziny i rodzaj ekranu, przyciemnianie, widok startowy.
- 0.7.0: przeciąganie kart w siatce, suwaki, przyciski − + i kolory na kafelku, potwierdzenie i PIN,
  wygaszacz z pogodą i zdjęciami.
- 0.6.0: kafelek „Otwórz panel” na liście Dashboardów vCLU, adres wykrywany sam.
- 0.5.0: automatyczne tworzenie z pokoi, szczegóły urządzenia z historią, wyszukiwarka dodawania, zawartość
  z pluginów, karty (nagłówek, lista, pokój, pogoda, kalendarz, zakupy, dashboard), pasek podsumowania,
  progi kolorów, cofanie, powielanie, przenoszenie, kopia zapasowa, zamek, wentylator, przycisk, liczba, kolor.
- 0.4.0: siatka kart, wskaźnik, wykres, motywy, widoczność warunkowa, tryb tabletu.
- 0.3.0: nazwa, kolor, przezroczystość i kształt kafelka.
- 0.2.0: widoki i rolety.
- 0.1.0: pierwsza wersja.

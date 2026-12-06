# www dash (@vonxavier/www-dash) 0.11.0

Twój własny panel domu w przeglądarce: na telefonie, tablecie na ścianie albo komputerze.
Ta instrukcja prowadzi krok po kroku. Nie trzeba umieć programować.

**Spis:** [Instalacja](#instalacja) · [Pierwszy panel](#pierwszy-panel) · [Obsługa](#obsługa) ·
[Układanie](#układanie-po-swojemu) · [Pluginy](#zawartość-z-pluginów) · [Tablet](#tablet-na-ścianie) ·
[Aktualizacja](#aktualizacja) · [Problemy](#coś-nie-działa)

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

**Krok 3. Ustaw login i hasło**

1. Przejdź do zainstalowanych pluginów. Na karcie **www dash** kliknij **⚙**.
2. **Nazwa użytkownika**: np. `dom` (bez dwukropka).
3. **Hasło**: wymyśl **nowe**, co najmniej 8 znaków. Zapamiętaj je.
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
2. Podaj nazwę i hasło z kroku 3.
3. Na telefonie dodaj stronę do ekranu głównego (menu przeglądarki → **Dodaj do ekranu głównego**).

**Krok 6 (wygodny skrót). Otwieranie z listy Dashboardów**

1. W panelu vCLU kliknij po lewej **Dashboards** i otwórz **www dash**.
2. Dotknij kafelka **Otwórz panel**. Strona otworzy się w nowej karcie i zapyta o hasło z kroku 3.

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

- Menu (widoki, szukanie, **✏️ Edytuj**) jest pod okrągłym znaczkiem **☰** w prawym górnym rogu. Dotknij go, a pasek
  się pokaże; dotknij **✕** albo widoku, a się schowa.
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
| **+ Widok** | nowa zakładka (najwyżej 6), np. „Piętro” |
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
Zdjęć kafelków może być najwyżej 12 w całym panelu.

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

## Wykresy na lata: InfluxDB i Grafana

Karty www dash pamiętają około doby. Żeby mieć wykresy z miesięcy i lat, wysyłaj pomiary do bazy **InfluxDB**,
a rysuj **Grafaną**. Wysyła istniejący plugin **InfluxDB Metrics**, a www dash mówi mu co. Wszystko działa
na Twoim serwerze, bez Dockera i bez chmury.

**Krok 1. Baza i Grafana na serwerze** (Debian/Ubuntu, jako root):

```bash
apt-get install -y curl gnupg wget apt-transport-https
mkdir -p /etc/apt/keyrings
curl --silent --location -O https://repos.influxdata.com/influxdata-archive.key
gpg --show-keys --with-fingerprint --with-colons ./influxdata-archive.key 2>&1 \
 | grep -q '^fpr::*24C975CBA61A024EE1B631787C3D57159FC2F927:$' \
 && cat influxdata-archive.key | gpg --dearmor > /etc/apt/keyrings/influxdata-archive.gpg \
 && echo 'deb [signed-by=/etc/apt/keyrings/influxdata-archive.gpg] https://repos.influxdata.com/debian stable main' > /etc/apt/sources.list.d/influxdata.list
apt-get update && apt-get install -y influxdb2
systemctl enable --now influxdb

wget -O /etc/apt/keyrings/grafana.asc https://apt.grafana.com/gpg-full.key
chmod 644 /etc/apt/keyrings/grafana.asc
echo "deb [signed-by=/etc/apt/keyrings/grafana.asc] https://apt.grafana.com stable main" > /etc/apt/sources.list.d/grafana.list
apt-get update && apt-get install -y grafana
systemctl enable --now grafana-server
```

**Krok 1 (wariant z Dockerem).** Jeśli wolisz Dockera, zamiast komend wyżej:

1. Zainstaluj Dockera z wtyczką Compose (instrukcja: docs.docker.com/engine/install).
2. Utwórz katalog, np. `mkdir ~/wykresy && cd ~/wykresy`, a w nim plik `docker-compose.yml`. Wpisz własne hasło
   i własny token (wygeneruj: `openssl rand -hex 32`):

```yaml
services:
  influxdb:
    image: influxdb:2
    restart: unless-stopped
    ports: ["8086:8086"]
    volumes: ["influx:/var/lib/influxdb2"]
    environment:
      DOCKER_INFLUXDB_INIT_MODE: setup
      DOCKER_INFLUXDB_INIT_USERNAME: admin
      DOCKER_INFLUXDB_INIT_PASSWORD: TWOJE_HASLO_MIN_8_ZNAKOW
      DOCKER_INFLUXDB_INIT_ORG: dom
      DOCKER_INFLUXDB_INIT_BUCKET: vclu
      DOCKER_INFLUXDB_INIT_ADMIN_TOKEN: TWOJ_TOKEN
  grafana:
    image: grafana/grafana
    restart: unless-stopped
    ports: ["3000:3000"]
    volumes: ["grafana:/var/lib/grafana"]
    environment:
      GF_SECURITY_ALLOW_EMBEDDING: "true"
      GF_AUTH_ANONYMOUS_ENABLED: "true"
      GF_AUTH_ANONYMOUS_ORG_ROLE: Viewer
volumes:
  influx:
  grafana:
```

3. Uruchom: `docker compose up -d`. Przy kolejnych uruchomieniach baza trzyma dane w woluminach.
4. **Pomiń Krok 2**: organizacja `dom`, bucket `vclu` i token (ten, który wpisałeś jako `TWOJ_TOKEN`) już istnieją.
5. W Kroku 4 wpisz adres serwera, a nie `127.0.0.1`, jeśli vCLU nie działa na tym samym komputerze.
6. W Kroku 5 w Grafanie wpisz URL bazy `http://influxdb:8086` (kontenery widzą się po nazwie).
7. **Pomiń też połowę Kroku 6**: osadzanie i dostęp anonimowy są już włączone w pliku powyżej.

Aktualizacja: `docker compose pull && docker compose up -d`.

**Krok 2. InfluxDB.** Otwórz `http://ADRES-SERWERA:8086`, kliknij **Get Started**, wpisz użytkownika i hasło,
organizację `dom` i bucket `vclu`. Na końcu kliknij **Configure Later**. Potem **Load Data → API Tokens →
Generate API Token → Custom API Token**, w **Buckets** zaznacz **Write** dla `vclu`, i skopiuj token (pokaże się raz).

**Krok 3. Plugin w vCLU.** Zainstaluj **InfluxDB Metrics** (zakładka Plugins) i zezwól mu na sieć lokalną.

**Krok 4. www dash.** Plugins → www dash → **⚙**, wypełnij pola InfluxDB (adres `http://127.0.0.1:8086`, gdy baza
stoi na tym samym komputerze co vCLU, w przeciwnym razie adres serwera; organizacja, bucket, token), Dalej,
Dalej (Dashboardy) i **Zapisz do modułu i przeładuj**. Po minucie **✏️ Edytuj → Ekran** pokaże
„InfluxDB: wysłano …”. Można też dodać kartę **Status InfluxDB**.

**Krok 5. Grafana.** Otwórz `http://ADRES-SERWERA:3000` (login i hasło `admin`, zmień hasło). **Connections →
Data sources → Add → InfluxDB**: Query language **Flux**, URL `http://127.0.0.1:8086`, Organization `dom`, Token,
Default Bucket `vclu`, **Save & test**. Potem **Dashboards → New → Add visualization** i zapytanie
(zmień ścieżkę urządzenia na swoją, wszystkie widać w www dash w szczegółach urządzenia):

```
from(bucket: "vclu")
  |> range(start: v.timeRangeStart, stop: v.timeRangeStop)
  |> filter(fn: (r) => r._measurement == "vclu" and r._field == "value" and r.path == "salon:temp")
  |> aggregateWindow(every: v.windowPeriod, fn: mean, createEmpty: false)
```

Zapisz dashboard. Każdy punkt ma znaczniki `path`, `name`, `area`, `type`, a pola `value` (a dla ściemniaczy
też `level`).

**Krok 6. Wykres w www dash.** W Grafanie włącz osadzanie: w pliku `/etc/grafana/grafana.ini` w sekcji `[security]`
ustaw `allow_embedding = true`, a w sekcji `[auth.anonymous]` ustaw `enabled = true` i `org_role = Viewer`
(inaczej ramka poprosi o login). Wykonaj `systemctl restart grafana-server`. Potem w panelu Grafany:
**menu panelu → Share → Link**, skopiuj link. W www dash: **✏️ Edytuj → + Dodaj → Karty dodatkowe → Wykres
Grafany**, **⚙** i wklej link; wybierz zakres czasu.

Uwaga: Grafana z dostępem anonimowym jest widoczna dla każdego w Twojej sieci. Nie wystawiaj jej do internetu.
Grafana otwarta z innego adresu niż www dash (np. przez VPN zamiast sieci domowej) pokaże się tylko wtedy, gdy
w karcie wpiszesz adres osiągalny z tego urządzenia.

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
   - **🖼 Wgraj zdjęcia wygaszacza**: do 5 naraz (nowe zastępują stare), zmieniają się co 15 sekund.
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
| Ciągle pyta o hasło | hasło musi mieć min. 8 znaków; popraw w **⚙** |
| **Brak połączenia z vCLU** | vCLU jest wyłączone, przeładowuje się albo straciłeś Wi-Fi |
| Brak urządzeń na liście | urządzenia muszą być udostępnione w vCLU (np. `exposeRegistry()` w module) |
| Nie da się sterować urządzeniem | jest tylko do odczytu albo wymaga PIN-u w vCLU |
| „brak historii” | vCLU nie ma jeszcze zapisanych zmian tego urządzenia |
| Karta dashboardu jest pusta | sprawdź, czy panel vCLU działa na porcie 8080 i czy dashboard ma przyznany dostęp |
| Żółty pasek o wersji | wykonaj kroki z [Aktualizacji](#aktualizacja) |

Miałeś wcześniej ręczny moduł `modules/www.lua`? Usuń z `modules/init.lua` linię `require("www")`.

## Bezpieczeństwo

- To zwykłe HTTP: używaj tylko w domu lub przez VPN, z osobnym hasłem. **Nie wystawiaj portu do internetu.**
- Kto zna hasło, steruje wszystkim, co widać. Profile dostępu vCLU nie są tu stosowane.
- Urządzenia z PIN-em lub tylko do odczytu nie dają się sterować.
- W kartach „Strona WWW” i „Obraz” podawaj tylko zaufane adresy.

## Ograniczenia

- Testowane na atrapie vCLU, nie na żywym sprzęcie. Pogoda, kalendarz, dashboardy pluginów w karcie,
  kolor, rolety i termostat mogą wymagać poprawek.
- Strona nie działa przez chmurę vCLU ani w aplikacji vclu.
- Brak mapy, odtwarzaczy muzyki i panelu alarmu.
- Zmiana portu może wymagać restartu vCLU.
- Zdjęć kafelków jest najwyżej 12, a każde jest zmniejszane do około 85 kB (pamięć vCLU jest ograniczona).

## Zmiany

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

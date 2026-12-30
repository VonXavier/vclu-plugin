# Dashboard Total (@vonxavier/dashboard-total) 0.4.0

Jeden natywny dashboard vCLU (bez własnej strony HTML): działa w aplikacji vclu i w panelu vCLU (`/d/dashtotal`),
a wszystko da się zmieniać palcem w zakładce **Układ**. Łączy silnik pluginu Auto & Edit Dashboard
(kafle z rejestru, nazwy, sekcje, strony, motywy) z pomysłami z www-dash, zrobionymi natywnie.

Zakładki u góry:

- `dashtotal`: strona główna: czipy w nagłówku (ile świateł świeci, średnia temperatura, kto jest w domu), sceny, kafle z sekcji, pogoda, kamery, kalendarz, Frigate, link do Grafany
- `dashtotal_p1` … `dashtotal_p6`: własne strony, `dashtotal_shop`: Zakupy
- `dashtotal_rooms`: Pokoje (kafel pokoju dla każdego obszaru z `expose`)
- `dashtotal_scenes`: Sceny i plany
- `dashtotal_energy`: przepływ energii (PV, sieć, bateria, dom)
- `dashtotal_charts`: wykresy wybranych odczytów
- `dashtotal_house`: Plan domu (kafelki pokoi, stuknięcie przełącza światła pokoju)
- `dashtotal_cfg`: edycja (`/d/dashtotal_cfg`)

Zakładki Pokoje, Sceny, Energia, Wykresy i Plan domu pojawiają się same, gdy jest co pokazać.

## Nowe w 0.6.1

- Pole kreatora **Nazwa dashboardu** jest teraz wymagane (wpisz np. `Dom`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Instalacja
1. W **Plugins → Repositories** dodaj `https://github.com/VonXavier/vclu-plugin`.
2. Zainstaluj **Dashboard Total**, kliknij **Konfiguruj**, ustaw PIN edytora (albo zostaw puste: logowanie do vCLU).
3. Kliknij **Zapisz do modułu i przeładuj**. Po aktualizacji pluginu zrób to samo jeszcze raz.

Jeśli używałeś Auto & Edit Dashboard, jego poprawki (nazwy, sekcje, ukryte, strony) zostaną jednorazowo
skopiowane przy pierwszym starcie. Stary plugin możesz potem odinstalować.

## Co skąd się bierze
- **Kafle**: obiekty z rejestru (włączniki, ściemniacze, rolety, termostaty, kolor, odczyty), jak w Auto & Edit.
- **Czipy, pokoje, sceny, plany, plan domu, energia, wykresy**: obiekty wystawione przez `expose()` (typ, nazwa i obszar).
  Czip „kto w domu” korzysta z obiektów typu `occupancy` (np. z pluginu Obecność).
- **Pogoda** (`@vclu/weather`), **Zakupy** (`zakupy`), **Grafana** (`historia`), **Frigate** (`@vclu/frigate`), **kamery** (`Camera.register`, np. Kamery Pro), **kalendarz** (`Calendar`): pojawiają się, gdy są zainstalowane.

## Rolety
Kafel rolety ma przyciski góra, stop i dół oraz suwak pozycji. Roleta z lamelami dostaje też suwak kąta 0–90°,
gdy vCLU zna jej kąt (potrzebna wersja vCLU z suwakiem lameli na kaflu).

## Własne dodatki
Jeśli istnieje globalna funkcja `DomDodatki(b)`, strona główna wywołuje ją pod sekcją pogody.
Można w niej dodać własne sekcje (`b:section(...)`). Błąd w funkcji trafia do logu i nie psuje dashboardu.

## Kolory (od 0.4.0)
W Układ → **Kolory** wybierz obiekt i ustaw kolor jego kafla albo całej sekcji (kolor obiektu ma pierwszeństwo). Kolor działa na kaflach, które go obsługują; pozostałe zostają bez zmian.

## Własne czipy (od 0.4.0)
W Układ → **Własne czipy** dodaj czip z odczytem (temperatura, wilgotność lub inny liczbowy): wybierz rodzaj, obszar albo cały dom, wartość (średnia, najwyższa, najniższa) i progi. Poniżej progu niskiego czip jest niebieski, powyżej wysokiego czerwony, pomiędzy zielony. Do 8 czipów.

## Przenoszenie wielu obiektów (od 0.4.0)
W Układ → **Przenoszenie wielu obiektów** zaznaczasz obiekty na liście (można zawęzić ją do jednej sekcji), a potem przenosisz je naraz do sekcji, do nowej sekcji albo na stronę, albo ukrywasz lub pokazujesz.

## Sceny i plany (zakładka Układ)
- **Sceny**: ustaw światła jak chcesz, wybierz zakres (cały dom albo jeden obszar), wpisz nazwę. Scena zapamiętuje stan świateł, ściemniaczy i włączników.
- **Plany**: wybierz scenę (albo „Zgaś wszystkie światła”), dni, wpisz godzinę `GG:MM`. Plan działa na czasie lokalnym vCLU i uruchamia się raz na minutę.
- Sceny i plany nigdy nie ruszają zamków, bram ani obiektów z listy wrażliwych słów.

## Energia i wykresy
W Układ → **Energia** wybierz rolę (PV, sieć, bateria, % baterii, dom) i obiekt z liczbą. Niewybrane role są pomijane.
W **Wykresy** dodaj odczyt (do 40); vCLU zbiera go co minutę i rysuje wykres 2 h / 24 h / 7 dni.

## Dostęp
- Edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU.
- Widok: PIN widoku, a bez niego logowanie do vCLU (opcja „wymagaj logowania”).
- PIN, który nie ma 4 cyfr, jest pomijany, a moduł pisze o tym w logu.
- Wrażliwe przełączniki (BRAMA, GARAZ, ALARM, ZAMEK, DRZWI) nie są widoczne przez chmurę, a w domu działają po przytrzymaniu.
- **Strona Wrażliwe**: wpisz „PIN strony Wrażliwe” (4 cyfry), a zakładka **Wrażliwe** zbierze wszystkie obiekty pasujące do wrażliwych słów. Znikną one z pozostałych stron. Strona ma własny PIN, nie jest udostępniana przez chmurę, a przełączniki nadal działają po przytrzymaniu. Bez tego PIN-u (albo przy wyłączonym ukrywaniu wrażliwych) zakładki nie ma, a obiekty zostają na swoich stronach.

## Ograniczenia
- Przetestowana tylko na atrapie vCLU; na żywym vCLU jeszcze nie. Jeśli coś nie działa, prześlij log modułu.
- Pokoje i plan domu potrzebują obiektów z obszarem (`area`) w `expose()`.
- Plan domu: do 12 pokoi, stuknięcie przełącza światła pokoju (wszystkie gasną albo zapalają się).
- Wykresy zbierają dane od dodania odczytu; historia sprzed tego nie istnieje.
- Wybrany obiekt w edytorze jest wspólny dla wszystkich.
- Ukrycie obiektu to porządek na ekranie, nie zabezpieczenie.

## Nowe w 0.6.0

- Motyw „Dzień / noc”: jasny od 7:00 do 19:00, w nocy ciemny (na vCLU 1.17+ zmienia się sam).

## Zmiany
- 0.5.0: osobna strona Wrażliwe z własnym PIN-em. Niesprawdzona na żywym vCLU.
- 0.4.0: kolory kafli i sekcji, własne czipy z kolorem według progów, przenoszenie wielu obiektów z listy z zaznaczaniem.
- 0.3.0: miejsce na własne sekcje: `DomDodatki(b)`. Niesprawdzona na żywym vCLU.
- 0.2.0: suwak lameli na kaflu rolety, stan ruchu i ustawianie pozycji. Niesprawdzona na żywym vCLU.
- 0.1.0: pierwsza wersja.

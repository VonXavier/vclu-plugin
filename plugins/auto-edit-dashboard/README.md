# Auto & Edit Dashboard (@vonxavier/auto-edit-dashboard) 0.5.1

Automatyczny dashboard z edycją w aplikacji vclu. Dashboardy (zakładki u góry):

- `autoedit`: strona główna (`/d/autoedit`)
- `autoedit_p1` … `autoedit_p6`: własne strony (od 0.3.0)
- `autoedit_shop`: zakładka Zakupy (od 0.3.0)
- `autoedit_cfg`: edycja (`/d/autoedit_cfg`)

## Nowe w 0.5.1

- Pole kreatora **Nazwa dashboardu** jest teraz wymagane (wpisz np. `Dom`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Instalacja
1. Dodaj repozytorium w **Plugins → Repositories**.
2. Zainstaluj plugin, kliknij **Konfiguruj**, ustaw PIN edytora (albo zostaw puste: wtedy logowanie do vCLU) i zapisz wygenerowany moduł.

## Edycja
Wybierz obiekt z listy, potem zmień. Poprawki są zapisane w `persist("autoedit")`,
kluczem jest ścieżka obiektu. Po zmianie ścieżki w OM poprawki tego obiektu przepadają.

## Wygląd (od 0.2.0)
Zakładka **Układ**: motyw, zdjęcie domu, tapeta, pogoda, kamery, rozmiar i ikona kafla, ikona sekcji.

- Pogoda pojawia się, gdy zainstalowany jest plugin `@vclu/weather`.
- Kamery trzeba najpierw zarejestrować w module (`Camera.register("furtka", {url = ...})`), potem dodać w edytorze jako `furtka=Furtka`. Przez chmurę są domyślnie ukryte.
- Po zmianie motywu lub tapety odśwież dashboard.
- Po aktualizacji pluginu kliknij **Konfiguruj** i zapisz moduł od nowa.

## Strony (od 0.3.0)
W edytorze, sekcja **Strony**: dodaj stronę (do 6), potem wybierz obiekt i ustaw „Strona wybranego obiektu”
albo wybierz sekcję i przenieś ją na dowolną stronę (też z powrotem na główną). Kolejność stron zmieniasz przyciskami „w lewo / w prawo” przy wybranej stronie. Każda strona to osobna zakładka u góry; pusta lub usunięta znika
z paska, a jej obiekty wracają na główną. Kolejność i ukrywanie działają jak wcześniej.

## Lista zakupów (od 0.3.0)
Gdy zainstalowany jest plugin **Lista zakupów** (`zakupy`), każda jego lista pojawia się z odhaczaniem,
usuwaniem i dopisywaniem. W **Wygląd → Lista zakupów** wybierasz: zakładka na górze (domyślnie),
sekcja na głównej (jak pogoda) albo wyłączona. Powiadomienia o nowych pozycjach obsługuje sam plugin zakupów.

## Dostęp
- Edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU.
- Widok: PIN widoku, a bez niego logowanie do vCLU (opcja „wymagaj logowania”; wyłączona = widok otwarty w sieci domowej).
- PIN, który nie ma 4 cyfr, jest pomijany, a moduł pisze o tym w logu.
- Wrażliwe przełączniki (słowa BRAMA, GARAZ, ALARM, ZAMEK, DRZWI) nie są widoczne w aplikacji przez chmurę, a w domu działają dopiero po przytrzymaniu.

## Ograniczenia
- Przetestowana w sandboxie vCLU; kreator i aplikacja na żywym vCLU jeszcze nie.
- Strony są stałą pulą 6 dashboardów; nieużywane są ukryte tylko w pasku zakładek.
- Wybrany obiekt w edytorze jest wspólny dla wszystkich.
- Listy wyboru mogą się odświeżyć dopiero po ponownym otwarciu dashboardu.
- Bez PIN-u i roli edytować może każdy zalogowany domownik.
- Ukrycie obiektu to porządek na ekranie, nie zabezpieczenie.

## Nowe w 0.5.0

- Motyw „Dzień / noc”: jasny od 7:00 do 19:00, w nocy ciemny (na vCLU 1.17+ zmienia się sam).

## Zmiany
- 0.4.0: przenoszenie sekcji między stronami, zmiana kolejności stron. Niesprawdzona na żywym vCLU.
- 0.3.0: własne strony (podział obiektów na zakładki), lista zakupów jako zakładka lub sekcja. Niesprawdzona na żywym vCLU.
- 0.2.0: motywy, zdjęcie domu, tapeta, pogoda, kamery, rozmiary i ikony kafli, zakładki widok/układ.
- 0.1.1: edytor i widok domyślnie za logowaniem, wrażliwe przełączniki z przytrzymaniem, ostrzeżenie o złym PIN-ie.
- 0.1.0: pierwsza wersja.

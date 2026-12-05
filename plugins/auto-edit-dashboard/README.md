# Auto & Edit Dashboard (@vonxavier/auto-edit-dashboard) 0.2.0

Automatyczny dashboard z edycją w aplikacji vclu. Dwa dashboardy:

- `autoedit`: widok (`/d/autoedit`)
- `autoedit_cfg`: edycja nazw, sekcji, widoczności i kolejności (`/d/autoedit_cfg`)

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

## Dostęp
- Edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU.
- Widok: PIN widoku, a bez niego logowanie do vCLU (opcja „wymagaj logowania”; wyłączona = widok otwarty w sieci domowej).
- PIN, który nie ma 4 cyfr, jest pomijany, a moduł pisze o tym w logu.
- Wrażliwe przełączniki (słowa BRAMA, GARAZ, ALARM, ZAMEK, DRZWI) nie są widoczne w aplikacji przez chmurę, a w domu działają dopiero po przytrzymaniu.

## Ograniczenia
- Przetestowana w sandboxie vCLU; kreator i aplikacja na żywym vCLU jeszcze nie.
- Wybrany obiekt w edytorze jest wspólny dla wszystkich.
- Listy wyboru mogą się odświeżyć dopiero po ponownym otwarciu dashboardu.
- Bez PIN-u i roli edytować może każdy zalogowany domownik.
- Ukrycie obiektu to porządek na ekranie, nie zabezpieczenie.

## Zmiany
- 0.2.0: motywy, zdjęcie domu, tapeta, pogoda, kamery, rozmiary i ikony kafli, zakładki widok/układ.
- 0.1.1: edytor i widok domyślnie za logowaniem, wrażliwe przełączniki z przytrzymaniem, ostrzeżenie o złym PIN-ie.
- 0.1.0: pierwsza wersja.

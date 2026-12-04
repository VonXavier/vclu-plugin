# Auto & Edit Dashboard (@vonxavier/auto-edit-dashboard) 0.1.0

Automatyczny dashboard z edycją w aplikacji vclu. Dwa dashboardy:

- `autoedit`: widok (`/d/autoedit`)
- `autoedit_cfg`: edycja nazw, sekcji, widoczności i kolejności (`/d/autoedit_cfg`)

## Instalacja
1. Dodaj repozytorium w **Plugins → Repositories**.
2. Zainstaluj plugin, kliknij **Konfiguruj**, ustaw PIN edytora i zapisz wygenerowany moduł.

## Edycja
Wybierz obiekt z listy, potem zmień. Poprawki są zapisane w `persist("autoedit")`,
kluczem jest ścieżka obiektu. Po zmianie ścieżki w OM poprawki tego obiektu przepadają.

## Ograniczenia 0.1.0
- Wersja nieprzetestowana: ani testami, ani na żywym vCLU.
- Wybrany obiekt w edytorze jest wspólny dla wszystkich.
- Listy wyboru mogą się odświeżyć dopiero po ponownym otwarciu dashboardu.
- Bez PIN-u i roli edytować może każdy domownik.
- Ukrycie obiektu to porządek na ekranie, nie zabezpieczenie.

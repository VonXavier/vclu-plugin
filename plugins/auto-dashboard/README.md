# Automatyczny Dashboard (@vonxavier/auto-dashboard)

Buduje dashboard ze wszystkich obiektów w rejestrze vCLU (światła, ściemniacze,
rolety, czujniki) i udostępnia go w aplikacji vclu. Wymaga vclu 1.13 lub nowszego
(Plugin API 2).

## Nowe w 0.4.1

- Pole kreatora **Nazwa dashboardu** jest teraz wymagane (wpisz np. `Dom`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Jak to działa
Plugin niczego sam nie steruje. Kreator generuje zwykły moduł Lua
(`modules/plugins/vonxavier__auto-dashboard.lua`) z `Dashboard.dynamic("auto")`.
Nowe obiekty pojawiają się same, bez zmian w module.

## Instalacja
1. Zainstaluj plugin na stronie **Pluginy** (`/plugins`).
2. Kliknij **Konfiguruj** → ustawienia (wszystkie mają sensowne wartości domyślne) → **Dalej**.
3. Krok z kodem pokazuje moduł. Kliknij **Zapisz**; vclu dopisze `require` i przeładuje Lua.
4. Dashboard: `http://IP-vclu:8080/d/auto` oraz w aplikacji vclu (vCLU musi być sparowany z chmurą).

## Ustawienia
- nazwa, liczba kolumn, odświeżanie w aplikacji
- **PIN** dashboardu (zalecane) i rola z chmury
- ukrywanie wrażliwych obiektów w aplikacji (domyślnie BRAMA, GARAZ, ALARM, ZAMEK, DRZWI)
- `hide`: ukrycie całkowite, `readonly`: tylko odczyt w aplikacji
- pokazywanie czujników

Po zmianie ustawień przejdź kreator ponownie: pokaże różnicę względem obecnego pliku.

## Bezpieczeństwo
Bez PIN-u każdy domownik z dostępem do dashboardu może sterować wszystkim, co na nim jest.
Ustaw PIN i sprawdź listę wrażliwych słów.

## Wariant bez pluginu: `auto.lua`
Ten sam pomysł jako zwykły moduł, gdy plugin nie działa:
1. Wgraj `auto.lua` do `modules/dashboards/auto.lua`.
2. W `modules/init.lua`, po załadowaniu `om.lua`, dodaj `require("dashboards/auto")`.
3. Dashboard: `/d/auto`.

## Nowe w 0.4.0

- Ustawienie „Motyw dzień / noc”: jasny od 7:00 do 19:00, w nocy ciemny.

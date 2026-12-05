# www dash (@vonxavier/www-dash) 0.4.0

Własny dashboard WWW: zdjęcie domu z obiektami albo siatka kart, stan odświeżany co 2 s.

## Instalacja
1. **Plugins → Repositories**: dodaj to repozytorium i zainstaluj **www dash**.
2. **Konfiguruj**: nazwa użytkownika, hasło (min. 8 znaków), port (domyślnie 8081).
3. Zapisz wygenerowany moduł.
4. Otwórz `http://IP-vclu:8081/dashboard/www`.

Jeśli masz ręczny moduł `modules/www.lua`, usuń z `modules/init.lua` linię `require("www")`.
Układ i zdjęcie zostają.

## Aktualizacja
**Sama aktualizacja pluginu nie zmienia strony.** Po aktualizacji otwórz **Konfiguruj**, zapisz moduł od nowa
i odśwież stronę. Od 0.4.0 strona sama ostrzega, gdy moduł jest starszy niż plugin.

## Widoki (do 6)
W **Edytuj**: **+ Widok** i **Widok** (nazwa, układ, kolejność, usuwanie).
- **Zdjęcie z obiektami**: obiekty przeciągasz po zdjęciu.
- **Siatka kart**: kolejność strzałkami ◀ ▶.

## Dodawanie
**+ Dodaj**: pojedynczy obiekt, cały obszar naraz albo karta: zegar, tekst, przycisk do widoku,
„zgaś światła w widoku”, obraz/kamera z adresu, strona WWW z adresu.

## Karty obiektów
| Obiekt | Co pokazuje |
|---|---|
| przełącznik, światło, ściemniacz | wł./wył., opcjonalnie suwak jasności |
| roleta | ▲ ■ ▼, ruch lub procent otwarcia |
| termostat | temperatura, zadana − / + |
| scena | uruchomienie dotknięciem |
| czujniki | wartość, wskaźnik albo wykres historii |

## Ustawienia karty (⚙)
Nazwa, rodzaj karty, ikona, kolor, przezroczystość, kształt (kafelek, koło, plakietka, sama ikona),
wielkość, wymaganie przytrzymania, widoczność warunkowa (gdy włączone, wyłączone, powyżej, poniżej).

## Ekran
Motyw (ciemny, jasny, czarny, granatowy), rozmiar kart, ukrycie paska (menu pod ☰), wygaszacz z zegarem,
powrót do pierwszego widoku, pełny ekran. Adres z `#2` otwiera widok numer 2.

## Bezpieczeństwo
- Zwykłe HTTP: tylko w sieci domowej lub przez VPN, z osobnym hasłem. Nie wystawiaj portu do internetu.
- Profile dostępu vCLU nie są stosowane.
- Strona nie działa przez chmurę vCLU.
- Obiekty o nazwach BRAMA, GARA, ALARM, ZAMEK, DRZWI, FURT i podobnych wymagają przytrzymania.
- Obiekty z PIN-em lub tylko do odczytu nie dają się sterować.
- Karta „Strona WWW” ładuje to, co podasz: dodawaj tylko zaufane adresy.
- W Dockerze bez sieci hosta wystaw port.

## Ograniczenia
- Testowane na atrapie vCLU. Termostat, sceny, suwak, historia i rolety nie były sprawdzone na żywym sprzęcie.
- Brak lameli, mapy, mediów, pogody, kalendarza, list zadań i panelu alarmu.
- Strona WWW z HTTPS lub blokadą ramek może się nie wyświetlić.
- Zmiana portu może wymagać restartu vCLU.

## Zmiany
- 0.4.0: siatka kart, wskaźnik, wykres, suwak, termostat, sceny, karty dodatkowe, ikony, motywy, widoczność warunkowa, tryb tabletu, ostrzeżenie o starym module.
- 0.3.0: nazwa, kolor, przezroczystość i kształt kafelka; mniejsze kafelki na telefonie.
- 0.2.0: widoki i rolety.
- 0.1.0: pierwsza wersja.

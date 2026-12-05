# www dash (@vonxavier/www-dash) 0.3.0

Własny dashboard WWW: zdjęcie domu w tle, obiekty przeciągane palcem, stan odświeżany co 2 s.

## Instalacja
1. **Plugins → Repositories**: dodaj to repozytorium i zainstaluj **www dash**.
2. **Konfiguruj**: nazwa użytkownika, hasło (min. 8 znaków), port (domyślnie 8081).
3. Zapisz wygenerowany moduł.
4. Otwórz `http://IP-vclu:8081/dashboard/www`, kliknij **Edytuj**, wgraj zdjęcie i dodaj obiekty.

Jeśli masz ręczny moduł `modules/www.lua`, usuń z `modules/init.lua` linię `require("www")`.
Układ i zdjęcie zostają.

## Aktualizacja
Zaktualizuj plugin, otwórz **Konfiguruj** i zapisz moduł od nowa. Układ z 0.1.0 staje się widokiem „Dom”.

## Widoki
W trybie **Edytuj**: **+ Widok**, **Nazwa**, **Usuń widok**. Najwyżej 6 widoków, każdy z własnym zdjęciem.

## Wygląd kafelka
W **Edytuj** kliknij **⚙**: własna nazwa, kolor po włączeniu, przezroczystość tła, kształt (kafelek lub koło).
Własna nazwa działa tylko na tej stronie. **Wygląd dla wszystkich w widoku** kopiuje kolor, przezroczystość i kształt.

## Rozmiar kafelków
Kafelki skalują się do szerokości zdjęcia. W **Edytuj** wybierzesz małe, średnie lub duże (osobno na każdym urządzeniu).

## Co obsługuje
- Przełączniki, światła i ściemniacze (wł./wył.), czujniki do odczytu.
- Rolety: ▲ góra, ■ stop, ▼ dół; stan to ruch albo procent otwarcia. Lameli jeszcze nie ma.
- Obiekty o nazwach BRAMA, GARA, ALARM, ZAMEK, DRZWI, FURT i podobnych wymagają przytrzymania.
- Obiekty z PIN-em lub tylko do odczytu nie dają się przełączać.

## Bezpieczeństwo
- Zwykłe HTTP: tylko w sieci domowej, z osobnym hasłem. Nie wystawiaj portu do internetu.
- Profile dostępu vCLU nie są stosowane.
- Strona nie działa przez chmurę vCLU.
- W Dockerze bez sieci hosta wystaw port.

## Ograniczenia
- Testowane na atrapie vCLU, jeszcze nie na żywym kreatorze.
- Zmiana portu może wymagać restartu vCLU.

## Zmiany
- 0.3.0: nazwa, kolor, przezroczystość i kształt kafelka; mniejsze kafelki na telefonie, długie nazwy się zawijają, kafelki nie wychodzą poza zdjęcie.
- 0.2.0: widoki i rolety.
- 0.1.0: pierwsza wersja.

# Car-Dash (@vonxavier/car-dash) 0.1.1

Dashboard do samochodu: CarPlay i Android Auto w aplikacji vclu. Obiekty wybierasz z listy w kreatorze,
a plugin zapisuje moduł z dashboardami [`:car()`](https://docs.vclu.pl/docs/mobile-app/car/lua/).

Wymagania: vCLU 1.17 lub nowszy, aplikacja vclu w telefonie.

> **Status:** sprawdzone tylko na symulowanym vCLU (składnia i generowany moduł). Jeszcze nie na żywej
> instalacji ani w samochodzie.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**.
2. Ustaw nazwę i opcjonalnie PIN dla bram. Zapisz.
3. Kliknij **Wykryj**: pojawi się lista obiektów, którymi da się sterować.
4. Przy wybranych ustaw **Na ekranie auta**, popraw napis (do 12 znaków) i kolejność.
5. Zapisz. Kreator pokaże moduł `modules/plugins/vonxavier__car-dash.lua` przed zapisem.
6. Przeładuj Lua i otwórz aplikację vclu, potem vclu na ekranie samochodu.

## Zasady

- Na jednym ekranie jest najwyżej 6 przycisków. Kolejne obiekty trafiają na następny dashboard (`Auto 2`).
- Z PIN-em bramy mają osobny dashboard (`Auto PIN`).
- Nowy obiekt z listy ma zawsze **Nie pokazuj**. Wyjście DOU to nie zawsze lampa.
- Brama i impuls wywołują `switchOn(czas)`. Sprawdź to na obiektach innych niż Grenton: jeśli ignorują
  czas, wyjście zostanie włączone.
- Kontaktron bramy: wartość 1 oznacza zamkniętą.
- Po zmianie wyboru przejdź kreator do końca i przeładuj Lua.

## Zmiany

- 0.1.1: plugin startuje od razu po instalacji (`"config": {}`). W 0.1.0 zostawał jako „not configured” i **Wykryj** nie działało.
- 0.1.0: pierwsza wersja.

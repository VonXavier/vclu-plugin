# Car-Dash (@vonxavier/car-dash) 0.2.0

Dashboard do samochodu: CarPlay i Android Auto w aplikacji vclu. Obiekty wybierasz z listy w kreatorze,
a plugin zapisuje moduł z dashboardami [`:car()`](https://docs.vclu.pl/docs/mobile-app/car/lua/).

Wymagania: vCLU 1.17 lub nowszy, aplikacja vclu w telefonie.

> **Status:** sprawdzone na vCLU 1.17.0 uruchomionym testowo z obiektami wirtualnymi (kreator, lista
> obiektów, moduł, dashboardy). Jeszcze nie na prawdziwym Grentonie ani w samochodzie.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**.
2. Wpisz nazwę dashboardu i opcjonalnie PIN dla bram.
3. W kroku **Urządzenia** kliknij **Dodaj ręcznie**, a potem wybierz **Obiekt z listy**. Powtórz dla każdego przycisku.
4. Ustaw, czym ma być na ekranie auta, napis (do 12 znaków) i kolejność.
5. W ostatnim kroku zapisz moduł `modules/plugins/vonxavier__car-dash.lua`.
6. Otwórz aplikację vclu, potem vclu na ekranie samochodu.

Scen nie ma na liście: wybierz typ **Scena** i wpisz ścieżkę, np. `scene:wyjscie`.
Na karcie pluginu widać powiązania wybranych obiektów z `wybor`. Tak działa lista w kreatorze,
plugin tymi obiektami nie steruje; robi to dopiero zapisany moduł.

## Zasady

- Na jednym ekranie jest najwyżej 6 przycisków. Kolejne obiekty trafiają na następny dashboard (`Auto 2`).
- Z PIN-em bramy mają osobny dashboard (`Auto PIN`).
- Brama i impuls wywołują `switchOn(czas)`. Sprawdź to na obiektach innych niż Grenton: jeśli ignorują
  czas, wyjście zostanie włączone.
- Brama typu **Brama / garaż** nie pyta w samochodzie przed otwarciem (ustawienie o pytaniu jej nie dotyczy).
  Jeśli auto ma pytać, wybierz dla niej **Przycisk z impulsem** (traci wtedy stan i osobny ekran z PIN-em).
- Kontaktron bramy: wartość 1 oznacza zamkniętą.
- Po zmianie wyboru przejdź kreator do końca i przeładuj Lua.

## Zmiany

- 0.2.0: poprawiony błąd, przez który brama z pytaniem o potwierdzenie zatrzymywała ładowanie modułów.
  vclu pozwala na to pytanie tylko przy przyciskach i scenach.
- 0.2.0: obiekty wybierane z listy rozwijanej (**Wykryj** nie mogło działać: plugin nie może czytać spisu
  rejestru). Nazwa dashboardu jest wymagana, dzięki temu plugin startuje po pierwszym kroku.
  Poprawka z 0.1.1 tego nie załatwiała.
- 0.1.1: plugin startuje od razu po instalacji (`"config": {}`). W 0.1.0 zostawał jako „not configured” i **Wykryj** nie działało.
- 0.1.0: pierwsza wersja.

# Grenton (@vonxavier/grenton-ha) 0.2.0

Pokazuje obiekty Grenton w Home Assistancie. W kreatorze wybierasz z listy obiekty (np. z projektu
zaimportowanego z Object Managera), które wystawić, jako co, z jaką nazwą i w którym pomieszczeniu.

vCLU sam wysyła każdy wystawiony obiekt do Home Assistanta przez MQTT (discovery), więc ten plugin tylko pisze
za Ciebie moduł z wywołaniami `expose()`. Drugi kierunek, czyli encje Home Assistanta w vCLU i w Grentonie,
to osobny plugin [Home Assistant](../home-assistant/README.md).

Wymagania: vCLU 1.15 lub nowszy, projekt z Object Managera zaimportowany do vCLU i włączone MQTT do Home Assistanta.

> **Status:** zapis wierszy z listy i generowany moduł sprawdzone na uruchomionym vCLU 1.17 (przez API kreatora).
> Sam panel w przeglądarce i Home Assistant nie były sprawdzane.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**. Pierwszy krok nie ma ustawień.
2. W kroku z urządzeniami dodaj wiersz i wybierz **Obiekt Grenton** z listy.
3. Ustaw **Wystaw w Home Assistancie jako**. Nazwę i pomieszczenie możesz zostawić puste: nazwa będzie z obiektu.
4. Zapisz. Kreator pokaże moduł `modules/plugins/vonxavier__grenton-ha.lua` przed zapisem.

Nic nie trafia do Home Assistanta samo: nowy wiersz ma **Nie wystawiaj**. Wyjście DOU to nie zawsze lampa,
może to być brama albo wyjście pomocnicze innego pluginu.

## Przejście z własnego modułu

Dodaj w kreatorze te same obiekty, które wystawiasz ręcznie, z tym samym typem, nazwą i pomieszczeniem.
Zapisz plugin, a potem usuń stary moduł. Ścieżki obiektów się nie zmieniają, więc encje w Home Assistancie
zostają te same (np. `light.clu221010884_dou0961`).

Nie trzymaj obu naraz: ten sam obiekt wystawiony dwa razy dostaje nazwę i pomieszczenie z tego, co wczytało się później.

## Typy

| W kreatorze | W Home Assistancie |
|---|---|
| Światło | `light`, wł./wył. |
| Przełącznik | `switch` (brama, pompa, gniazdo) |
| Ściemniacz | `light` z jasnością |
| Roleta | `cover` |
| Temperatura, Wilgotność | `sensor` z jednostką i klasą |
| Czujnik (liczba) | `sensor` |
| Czujnik tak/nie, Czujnik ruchu | `binary_sensor` |

Puste pomieszczenie jest pomijane (a nie wysyłane jako `""`), bo pusta wartość psuje m.in. zapis do InfluxDB.

## Zmiany

- 0.2.0: przycisk **Wykryj** i pole „Tylko te CLU” usunięte (w vCLU plugin nie może listować rejestru). Obiekt wybierasz z listy, nazwa może zostać pusta. Wymaga vCLU 1.15+.
- 0.1.0: pierwsza wersja. Wykrywanie obiektów CLU z rejestru, przejęcie nazw i pomieszczeń z istniejących `expose()`,
  moduł z `expose()` i ostrzeżeniem w logu, gdy obiektu nie ma w rejestrze.

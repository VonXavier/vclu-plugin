# Obecność domowników (@vonxavier/obecnosc) 0.2.1

Pokazuje w vCLU, **kto jest w domu**, i daje Grentonowi sygnały: ktoś jest w domu, pierwsza osoba wróciła, ostatnia wyszła.
Bez dodatkowych aplikacji: dane bierze z aplikacji vclu, którą domownicy już mają.

## Nowe w 0.2.1

- Pole kreatora **Tytuł powiadomień** jest teraz wymagane (wpisz np. `Obecność`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.
- Wpisany tytuł pojawia się w powiadomieniach o przyjściu i wyjściu. Po aktualizacji zapisz moduł w kreatorze ponownie.

## Zanim zaczniesz

- vCLU **1.13 lub nowszy**, sparowany z chmurą vclu (strona **Chmura** w panelu).
- Każdy domownik w aplikacji vclu **włącza udostępnianie obecności**. Telefon sam ocenia „w domu” lub „poza domem” po strefie GPS. Chmura nie zna położenia domu ani telefonu.
- Osoba, która nie udostępnia obecności, nie pojawi się na liście.

## Instalacja

1. **Plugins → Repositories**: dodaj `https://github.com/VonXavier/vclu-plugin` (raz).
2. Znajdź **Obecność domowników**, kliknij **Install**.
3. Kliknij **⚙** i wybierz, co ma robić (wszystko jest opcjonalne):
   - **ktoś jest w domu (stan)**: wyjście DOUT, ON gdy choć jedna osoba jest w domu,
   - **pierwsza osoba wraca (impuls)**: impuls, gdy dom był pusty,
   - **ostatnia osoba wychodzi (impuls)**: impuls, gdy dom się opróżnił, np. do uzbrojenia alarmu,
   - **powiadomienia**: wiadomość w aplikacji vclu o każdym przyjściu i wyjściu.
   Ścieżki wyjść bierzesz z **Debug → Registry**, np. `CLU123456789.DOU0123`.
4. Zapisz moduł w kroku **Kod** po obejrzeniu zmian.

## Co powstaje w vCLU

- **Ktoś w domu**: czujnik obecności (`occupancy`),
- po jednym czujniku **dla każdego domownika**, nazwany jego imieniem z aplikacji.

Czujniki są widoczne w Home Assistant, HomeKit, dashboardach i na MQTT jak inne obiekty. Pojawiają się same, także gdy ktoś włączy udostępnianie później (do minuty).

## Ograniczenia

- Obecność to strefa GPS z aplikacji, nie sieć Wi-Fi. Telefon ocenia ją po swojemu, więc zmiana może przyjść z opóźnieniem.
- Poziom baterii i nazwa sieci Wi-Fi telefonu **nie są dostępne**: chmura vclu nie przekazuje ich do vCLU.
- Po restarcie vCLU pierwsza lista tylko ustawia stan, bez impulsów i powiadomień.

## Coś nie działa

- Brak czujników: sprawdź, czy vCLU jest sparowany z chmurą i czy domownik włączył udostępnianie w aplikacji.
- W logu „nie znaleziono obiektu”: popraw ścieżkę wyjścia według **Debug → Registry**.

## Nowe w 0.2.0

- Od vCLU 1.17 powiadomienia mają własnego nadawcę `obecnosc`: na stronie Powiadomienia można go osobno wyciszyć albo wybrać mu kanały. Na starszym vCLU idą jak dotąd. Po aktualizacji otwórz kreator i zapisz moduł ponownie.

# Strażnik CLU (@vonxavier/straznik-clu) 0.5.3

Pilnuje CLU Grentona: gdy CLU się zrestartuje albo przestanie odpowiadać, dostajesz powiadomienie w aplikacji vclu.
Oparty na [tutorialu 19 z dokumentacji vCLU](https://docs.vclu.pl/docs/tutorials/tutorial-19-monitoring-clu/),
ale z kreatorem i powiadomieniami przez chmurę vclu, bez Telegrama.

Wymagania: vCLU 1.13 lub nowszy, projekt z Object Managera zaimportowany do vCLU, klucze CLU ustawione w vCLU.
Do powiadomień vCLU musi być sparowany z chmurą vclu.

> Jeśli w Logach pojawia się „brak odpowiedzi” przy działającym CLU, sprawdź klucze projektu i numer seryjny.

## Nowe w 0.5.3

- Poprawione pytanie do CLU (`<numer>:get(0)` przez `executeAsync(skrypt, done)`). Wcześniej runda stawała na pierwszym zdalnym CLU.
- Bezpiecznik 20 s: zgubione pytanie nie zatrzymuje rundy, tylko liczy się jako brak odpowiedzi.
- Lokalny obiekt vCLU (bez `executeAsync`) odczytywany jest wprost, a w trybie automatycznym pomijany, bo to nie fizyczne CLU.
- Po aktualizacji zapisz plugin ponownie w **Konfiguruj**, żeby kreator wygenerował nowy moduł.

## Nowe w 0.5.1

- Pole kreatora **Co ile sekund pytać** jest teraz wymagane (wpisz np. `60`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**. Domyślnie plugin **sam znajduje wszystkie CLU w rejestrze vCLU** i je pilnuje.
2. W polu **Pomiń CLU** wpisz numery do pominięcia (np. panel WiFi Smart Panel), po przecinku.
3. Opcjonalnie dodaj CLU ręcznie w liście urządzeń (nazwa i numer z **Debug → Registry**): takie wiersze są pilnowane zawsze i mają własną nazwę w powiadomieniu.
4. Zapisz. W Logach zobaczysz `[Strażnik CLU] rejestr: znalezione CLU do pilnowania: ...`, potem `pilnuję CLU: N z M`, a po 30 sekundach pierwszy odczyt.

Przycisk **Wykryj** został usunięty: kreator działa w piaskownicy bez wglądu w rejestr, a skan w module go ma.

## Jak działa

- Co minutę pyta każde CLU o czas pracy (cecha 0, Uptime). CLU są pytane po kolei, bo Grenton gubi pakiety UDP wysyłane seriami.
- Czas startu to teraz minus Uptime. Zapisuje się trwale, więc przetrwa reload modułu i restart vCLU.
- **Restart** jest zgłaszany, gdy start przesunie się o więcej niż tolerancja (domyślnie 120 s): chroni to przed opóźnieniami sieci i dryfem zegara CLU.
- **Brak odpowiedzi** po trzech nieudanych pytaniach z rzędu (około 3 minuty), a po odzyskaniu łączności komunikat o powrocie.

## Ustawienia

| Pole | Domyślnie | Co robi |
|---|---|---|
| Co ile sekund pytać | 60 | Odstęp między rundami |
| Tolerancja restartu | 120 s | Próg przesunięcia czasu startu |
| Ile nieudanych pytań | 3 | Próg „nie odpowiada” |
| Powiadomienia w aplikacji vclu | włączone | Wyłączone: tylko wpisy w Logach |
| Tylko administratorzy | wyłączone | Domyślnie dostają wszyscy domownicy |

## Kafelek w dashboardzie

Dla każdego pilnowanego CLU powstaje czujnik **„<nazwa>: czas pracy”** w godzinach (ścieżka `straznik.<numer>`).
Dodajesz go do dashboardu jak każde urządzenie, np. w www dash **Dodaj → Moje urządzenia**, w Dashboard Pro
i w aplikacji vclu. Po restarcie CLU wartość spada do zera, więc od razu widać świeży start. Wyłączysz go
w ustawieniach (**Kafelek „czas pracy”**). Dokładna godzina startu jest w powiadomieniu i w Logach.

## Uwagi

- Brak wpisów w Logach: zły numer seryjny albo CLU nie jest w rejestrze (**Debug → Registry**).
- Fałszywe restarty: zwykle zegar (NTP) na CLU albo na serwerze vCLU.
- Co działo się w domu przed restartem, sprawdzisz w **Narzędzia → Historia i audyt** (dla obiektów z listy synchronizacji).
- Moduł eksportuje `start(id)`: czas ostatniego startu CLU, np. do pokazania na dashboardzie.
- Ręczne zmiany w module znikają przy następnym zapisie kreatora.

## Nowe w 0.5.0

- Od vCLU 1.17 powiadomienia wysyłane do wszystkich mają własnego nadawcę `straznik-clu`: na stronie Powiadomienia można go osobno wyciszyć albo wybrać mu kanały. Powiadomienia tylko dla administratorów i na starszym vCLU idą jak dotąd. Po aktualizacji otwórz kreator i zapisz moduł ponownie.

## Zmiany

- 0.5.3: poprawna sygnatura `executeAsync`, skrypt `<id>:get(0)`, bezpiecznik 20 s, pomijanie lokalnego vCLU w trybie automatycznym.
- 0.4.0: automatyczne znajdowanie CLU w rejestrze przez moduł, pole „Pomiń CLU”, bez przycisku Wykryj (kreator nie widzi rejestru).
- 0.3.3: **Wykryj** czyta CLU z tabeli `_registry` (w piaskownicy pluginu `_` ma tylko `get`, bez `list`).
- 0.3.2: **Wykryj** łapie rejestr przy ładowaniu pluginu (jak inne pluginy) i przy błędzie podaje jego przyczynę.
- 0.3.1: poprawione **Wykryj**: CLU są czytane z rejestru przez `_:list()` (poprzednia wersja nie miała dostępu do globali).
- 0.3.0: kafelek „czas pracy” (godziny) dla każdego CLU do dodania w dashboardzie.
- 0.2.0: **Wykryj** pokazuje CLU z rejestru vCLU z zaznaczaniem, które pilnować.
- 0.1.0: pierwsza wersja. Kreator listy CLU, wykrywanie restartu i braku odpowiedzi, powiadomienia w aplikacji vclu.

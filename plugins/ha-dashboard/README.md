# Dashboard HA (@vonxavier/ha-dashboard) 0.1.0

Sam tworzy w **Home Assistancie** dashboard ze **wszystkimi dostępnymi encjami**. Nic nie piszesz i nie wklejasz:
podajesz adres i token, a w lewym menu Home Assistanta pojawia się nowa pozycja z gotowym dashboardem.

- **zakładka na każde pomieszczenie** (według pomieszczeń z Home Assistanta), a w niej karty pogrupowane
  według rodzaju: światła, przełączniki, rolety, klimat, czujniki i tak dalej,
- **karty dobrane do encji:** termostat dla klimatu, podgląd dla kamer, sterowanie dla odtwarzaczy,
  panel dla alarmu, prognoza dla pogody, lista dla zadań, kalendarz,
- zakładka **Bez pomieszczenia** dla encji, które nie mają przypisanego pomieszczenia,
- zakładka **Techniczne** na diagnostykę i konfigurację urządzeń (zasięg, bateria, wersje),
- zakładka **Start** z podsumowaniem,
- encje ukryte przez Ciebie w Home Assistancie są pomijane,
- odświeżanie samo: nowe urządzenia i pomieszczenia pojawiają się po starcie vCLU i co kilka godzin.

Obiekty Grenton, które wystawiasz do Home Assistanta pluginem [Grenton](../grenton-ha/README.md), są dla Home Assistanta
zwykłymi encjami, więc też lądują na tym dashboardzie.

## Jak zacząć (5 minut)

1. W vCLU: **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin` (jeśli jeszcze nie ma),
   potem zainstaluj **Dashboard HA** i zezwól na dostęp do sieci lokalnej.
2. W Home Assistancie kliknij swoją nazwę na dole lewego menu → **Bezpieczeństwo** → na dole
   **Długoterminowe tokeny dostępu** → **Utwórz token**. Skopiuj go (pokazuje się tylko raz).
   **Konto musi być administratorem**, bo plugin tworzy dashboard. Możesz użyć tego samego tokenu co w pluginie Home Assistant.
3. W ustawieniach pluginu wpisz **Adres Home Assistanta** (np. `http://192.168.1.20:8123`) i **token**, zapisz.
4. Po kilkunastu sekundach w lewym menu Home Assistanta pojawi się dashboard (domyślnie **Cały dom**).
   Jeśli menu się nie odświeżyło, odśwież stronę (F5).

Wynik (ile encji, ile pomieszczeń) i ewentualny błąd są w logu pluginu. Dashboard możesz też zbudować od razu akcją
**Utwórz lub odśwież** na stronie pluginu.

## Ustawienia

| Ustawienie | Co robi |
|---|---|
| Adres Home Assistanta | Z portem, bez końcowego ukośnika. |
| Długoterminowy token dostępu | Token administratora z Home Assistanta. |
| Nazwa dashboardu | Napis w lewym menu Home Assistanta. Zmiana nazwy zmienia ją też w istniejącym dashboardzie. |
| Adres dashboardu | Końcówka adresu, np. `vclu-caly-dom`. Małe litery, cyfry i myślniki, **musi zawierać myślnik** (wymóg Home Assistanta). Zmiana tworzy nowy dashboard, stary zostaje do ręcznego usunięcia. |
| Pomijaj domeny | Domyślnie `tts,stt,wake_word,conversation,ai_task`: encje, które nic nie pokazują. Wyczyść pole, żeby były naprawdę wszystkie. |
| Encje techniczne w osobnej zakładce | Wyłącz, jeśli diagnostyka ma być razem z resztą w pomieszczeniach. |
| Buduj po starcie vCLU i po zapisie ustawień | Włączone: dashboard powstaje po 15 sekundach od startu pluginu. |
| Odświeżaj co | Co ile godzin (domyślnie 6). `0` = tylko po starcie i akcją ręczną. |

## Ważne: ręczne zmiany znikają

Dashboard jest **generowany od nowa** przy każdym odświeżeniu. Nie edytuj go w Home Assistancie, bo zmiany zostaną nadpisane.
Chcesz własny układ? Otwórz dashboard → ołówek → trzy kropki → **Edytor surowej konfiguracji**, skopiuj całość
i wklej do własnego, osobnego dashboardu. Tam nikt niczego nie nadpisze.

Wyłączenie **Buduj po starcie…** i ustawienie **Odświeżaj co** na `0` zatrzymuje automat: dashboard odświeża się wtedy
tylko akcją **Utwórz lub odśwież**.

## Jak to działa

- Plugin łączy się z WebSocketem Home Assistanta (`/api/websocket`), loguje tokenem i pyta o: stany encji, pomieszczenia,
  urządzenia i rejestr encji. Z tego składa konfigurację Lovelace.
- Pomieszczenie encji to jej własne przypisanie albo pomieszczenie jej urządzenia.
- Dashboard tworzy poleceniem Home Assistanta `lovelace/dashboards/create` (tylko za pierwszym razem), a zawartość
  zapisuje przez `lovelace/config/save`. To zwykły dashboard w trybie edycji z interfejsu, widoczny w menu.
- Przy odświeżaniu co kilka godzin plugin zapisuje dashboard tylko wtedy, gdy się zmienił.
- Wszystko działa lokalnie, bez chmury. Uprawnienie sieci domowej obejmuje porty 8123, 80 i 443.
- Plugin niczym nie steruje: tylko układa dashboard. Sterujesz już w samym Home Assistancie.

## Z modułu, ręcznie

```lua
local d = Plugin.getPlugin("@vonxavier/ha-dashboard")
d:build(function(ok, tekst) print(tekst) end)
```

## Gdy coś nie działa

| W logu | Co zrobić |
|---|---|
| `the token was refused` | Token jest zły albo skasowany. Utwórz nowy i wklej do ustawień. |
| `entities: ... (the token must belong to an administrator)` | Token należy do konta bez uprawnień administratora. Utwórz go na koncie administratora. |
| `creating the dashboard: ...` | Dashboard o takim adresie już istnieje, ale w trybie YAML. Zmień **Adres dashboardu**. |
| `WebSocket not opened` albo brak odpowiedzi | Sprawdź adres i port oraz czy vCLU ma dostęp do sieci lokalnej. |
| `this vclu cannot send over a WebSocket` | Ta wersja vCLU nie pozwala wysyłać przez WebSocket. Zaktualizuj vCLU. |

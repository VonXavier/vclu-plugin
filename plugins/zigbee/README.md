# Zigbee (@vonxavier/zigbee) 0.2.1

Urządzenia Zigbee w vCLU przez Zigbee2MQTT, klikane w kreatorze, bez pisania kodu. Plugin robi to samo co
[tutorial Zigbee w dokumentacji vCLU](https://docs.vclu.pl/docs/tutorials/tutorial-7-zigbee/), ale dla
wszystkich urządzeń naraz: czujniki, światła, gniazda, rolety, termostaty i przyciski.

Wymagania: vCLU 1.14 lub nowszy i Zigbee2MQTT podłączony do tego samego brokera MQTT co vCLU. Koordynator może być
dowolny obsługiwany przez Zigbee2MQTT (np. SONOFF Dongle Plus, ConBee II): plugin z nim nie rozmawia, czyta tylko MQTT.
Jeśli Zigbee2MQTT już działa, np. z Home Assistantem, nic nie trzeba parować od nowa. Jak postawić Zigbee2MQTT i sparować urządzenie: kroki 1 i 2 tutoriala.

> **Status:** sprawdzony na atrapie vCLU połączonej z żywą siecią Zigbee (Zigbee2MQTT 2.14, ConBee II, 15 urządzeń):
> lista, odczyty i sterowanie światłem. Kreatora i wtyczki w działającym vCLU jeszcze nie sprawdzono.

## Nowe w 0.2.1

- Pole kreatora **Temat bazowy Zigbee2MQTT** jest teraz wymagane (wpisz np. `zigbee2mqtt`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**.
2. Jeśli w `configuration.yaml` Zigbee2MQTT masz inny `mqtt.base_topic` niż `zigbee2mqtt`, wpisz go. Zapisz.
3. **Wykryj**: plugin czyta listę urządzeń z `zigbee2mqtt/bridge/devices` i pokazuje każdą wartość osobno
   (np. czujnik SNZB-02D to temperatura, wilgotność i bateria).
4. Popraw nazwy i pomieszczenia, wybierz **Wystaw w vCLU jako** albo **Nie wystawiaj**,
   opcjonalnie wpisz **Obiekt Grenton**. Zapisz. Kreator pokaże moduł przed zapisem.

Bateria nigdy nie trafia do Apple Home (`homekit = false`).

## Gdzie trafiają urządzenia

Plugin nie zakłada jednego układu instalacji. Ustawienie **Gdzie wystawiać urządzenia** dotyczy wszystkich, a pole
**Gdzie wystawić** na liście zmienia je dla pojedynczej wartości. W aplikacji vCLU i na dashboardach są zawsze.

| Wybór | Home Assistant (MQTT) | Apple Home | Dla kogo |
|---|---|---|---|
| Automatycznie (domyślnie) | tylko gdy Zigbee2MQTT sam tam nie wysyła | tak | większość instalacji |
| Wszędzie | tak | tak | Home Assistant ma dostawać urządzenia od vCLU |
| Aplikacja vCLU i Apple Home | nie | tak | bez Home Assistanta albo ma je już z Zigbee2MQTT |
| Aplikacja vCLU i Home Assistant | tak | nie | Apple Home obsługuje ktoś inny |
| Tylko aplikacja vCLU i dashboardy | nie | nie | vCLU jako jedyne centrum |

„Automatycznie” sprawdza w `zigbee2mqtt/bridge/info`, czy Zigbee2MQTT ma włączoną własną integrację z Home Assistantem.
Jeśli tak, Home Assistant zna już te urządzenia i drugi raz byłyby tam kopiami. Wybór zapada przy zapisie kreatora
i jest opisany w pierwszych liniach modułu; po zmianie w Zigbee2MQTT zapisz kreator ponownie.

**Obiekt Grenton** jest opcjonalny, plugin działa też bez niego. **Kierunek powiązania z Grentonem** pozwala ograniczyć
to, co da się ustawić (światło, przełącznik, roleta, nastawa), do jednego kierunku. Przy „Tylko z Grentona do Zigbee”
restart vCLU niczego nie przełącza.

## Co wykrywa

| Z Zigbee2MQTT | W vCLU | Grenton |
|---|---|---|
| Światło (stan, jasność, barwa) | światło 0-1 | w obie strony |
| Przełącznik, gniazdo, każde wyjście osobno (`state_l1`, `state_l2`) | przełącznik 1/0 | w obie strony |
| Roleta (pozycja) | roleta 0-100 | w obie strony |
| Temperatura, wilgotność, bateria, moc, energia, ciśnienie, jasność, CO2, PM2.5 | odczyt | do Grentona |
| Ruch, obecność, kontaktron, zalanie, dym, gaz | czujnik tak/nie (kontaktron: 1 = otwarte) | do Grentona |
| Termostat | nastawa i temperatura osobno | nastawa w obie strony |
| Przycisk (`action`) | ostatnie naciśnięcie (`single`, `double`...) | impuls 1→0 przy każdym naciśnięciu |
| Zamek | tylko odczyt (vCLU nie otwiera drzwi) | do Grentona |

Pomijane: ustawienia urządzenia (kategoria `config`), opcje złożone (np. `color_options`), `linkquality`, aktualizacje. Diagnostyka poza baterią jest na
liście jako **Nie wystawiaj**.

Nazwa w Zigbee2MQTT z ukośnikiem, np. `salon/czujnik`, daje od razu pomieszczenie `salon`. Nazwy z więcej
niż jednym `/` są pomijane (uprawnienia MQTT pluginu obejmują dwa poziomy).

## Własny moduł

```lua
local zb = Plugin.getPlugin("@vonxavier/zigbee")
local temp = zb:device("salon_czujnik", { kind = "number", property = "temperature" })
expose(temp, "temperature", { path = "zigbee.salon_temp", name = "Temperatura", area = "Salon" })

local lamp = zb:device("salon_lampa", { kind = "light", brightness = "brightness" })
local btn = zb:device("przycisk", { kind = "action" })
btn:onAction(function(a) if a == "single" then lamp:toggle() end end)

zb:command("salon_lampa", { state = "ON", brightness = 120, transition = 2 })
```

Rodzaje (`kind`): `number`, `setpoint`, `binary`, `switch`, `light`, `cover`, `text`, `action`.
`zb:state("nazwa")` daje ostatnią wiadomość urządzenia, `obj:isOnline()` jego dostępność.

## Uwagi

- Żeby vCLU miał wartości od razu po restarcie, włącz **retain** przy urządzeniu w Zigbee2MQTT (jak w tutorialu).
  Światła, gniazda i rolety plugin dopytuje sam (`/get`).
- Dostępność (`online`/`offline`) działa, gdy w Zigbee2MQTT jest włączona opcja availability. Gdy jest wyłączona, stare
  wpisy z brokera są pomijane, a urządzenie jest dostępne od pierwszej wiadomości.
- Jeśli bierzesz już te same urządzenia z Home Assistanta (plugin Home Assistant), odznacz je tam, inaczej będą w vCLU
  podwójnie.
- Grupy z Zigbee2MQTT nie są wykrywane, ale działają we własnym module: `zb:device("nazwa_grupy", { kind = "light" })`.
- Temat bazowy ma jeden poziom, a plugin obsługuje jeden Zigbee2MQTT naraz.
- Ręczne zmiany w module znikają przy następnym zapisie kreatora.

## Zmiany

- 0.2.0: wybór, gdzie trafiają urządzenia (całość i pojedyncze wartości), oraz kierunku powiązania z Grentonem.
  Domyślnie bez kopii w Home Assistancie, gdy Zigbee2MQTT sam tam wysyła. Poprawki: kontaktron pokazywał otwarte jako
  zamknięte; czujnik tak/nie we własnym module bez `on` i `off` nie wracał do 0; wyłączona dostępność nie pokazuje już
  martwych urządzeń jako online; polskie wielkie litery nie znikają z nowych identyfikatorów (zapisane zostają);
  ponad 100 powiązanych wartości nie zatrzymuje modułu.
  **Po aktualizacji** kliknij Wykryj i zapisz kreator. Kopie, które już są w Home Assistancie, trzeba usunąć tam ręcznie.
  Kto odwrócił kontaktron po swojej stronie (`1` = zamknięte), musi to cofnąć.
- 0.1.2: temat bazowy jest polem wymaganym, żeby zapisane ustawienia nie były puste (plugin z pustą konfiguracją się nie uruchamia).
- 0.1.1: poprawiony opis uprawnień MQTT (instalacja zgłaszała błąd pola `why`).
- 0.1.0: pierwsza wersja. Kreator z listy urządzeń Zigbee2MQTT, światła, przełączniki, rolety, odczyty, czujniki
  tak/nie, termostaty, przyciski, przypisanie do obiektów Grenton.

# Zigbee (@vonxavier/zigbee) 0.1.2

Urządzenia Zigbee w vCLU przez Zigbee2MQTT, klikane w kreatorze, bez pisania kodu. Plugin robi to samo co
[tutorial Zigbee w dokumentacji vCLU](https://docs.vclu.pl/docs/tutorials/tutorial-7-zigbee/), ale dla
wszystkich urządzeń naraz: czujniki, światła, gniazda, rolety, termostaty i przyciski.

Wymagania: vCLU 1.14 lub nowszy, Zigbee2MQTT z koordynatorem USB (np. SONOFF Dongle Plus), podłączony do tego
samego brokera MQTT (Mosquitto) co vCLU. Jak postawić Zigbee2MQTT i sparować urządzenie: kroki 1 i 2 tutoriala.

> **Status:** sprawdzony na atrapie Zigbee2MQTT (lista urządzeń, wiadomości, komendy). Na żywej sieci Zigbee jeszcze nie.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**.
2. Jeśli w `configuration.yaml` Zigbee2MQTT masz inny `mqtt.base_topic` niż `zigbee2mqtt`, wpisz go. Zapisz.
3. **Wykryj**: plugin czyta listę urządzeń z `zigbee2mqtt/bridge/devices` i pokazuje każdą wartość osobno
   (np. czujnik SNZB-02D to temperatura, wilgotność i bateria).
4. Popraw nazwy i pomieszczenia, wybierz **Wystaw w vCLU jako** albo **Nie wystawiaj**,
   opcjonalnie wpisz **Obiekt Grenton**. Zapisz. Kreator pokaże moduł przed zapisem.

Wystawione obiekty trafiają do Home Assistanta i Apple Home jak w tutorialu. Bateria idzie tylko do
Home Assistanta (`homekit = false`).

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

Pomijane: ustawienia urządzenia (kategoria `config`), `linkquality`, aktualizacje. Diagnostyka poza baterią jest na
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
- Dostępność (`online`/`offline`) wymaga włączonej opcji availability w Zigbee2MQTT.
- Ręczne zmiany w module znikają przy następnym zapisie kreatora.

## Zmiany

- 0.1.2: temat bazowy jest polem wymaganym, żeby zapisane ustawienia nie były puste (plugin z pustą konfiguracją się nie uruchamia).
- 0.1.1: poprawiony opis uprawnień MQTT (instalacja zgłaszała błąd pola `why`).
- 0.1.0: pierwsza wersja. Kreator z listy urządzeń Zigbee2MQTT, światła, przełączniki, rolety, odczyty, czujniki
  tak/nie, termostaty, przyciski, przypisanie do obiektów Grenton.

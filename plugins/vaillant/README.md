# Vaillant eBusd (@vonxavier/vaillant) 0.1.0

Kocioł lub pompa ciepła **Vaillant** w vCLU, Home Assistancie, HomeKit i Grentonie, przez
[ebusd](https://github.com/john30/ebusd) i MQTT. Działa lokalnie, bez chmury Vaillanta.

```
Vaillant ── eBUS (2 żyły) ── adapter eBUS ── ebusd ── broker MQTT ── vCLU
```

**Wersja 0.1.0 tylko czyta.** Niczego nie zapisuje do pieca ani regulatora (nie ma nawet uprawnienia do `/set`).

> **Status:** sprawdzona w silniku vCLU z prawdziwym ebusd 26.1 i brokerem MQTT, na testowych telegramach,
> oraz z wbudowanym symulatorem. **Jeszcze nie na prawdziwym piecu.**

## Co dostajesz

- ciśnienie wody, temperatury zasilania i powrotu, płomień, pompa,
- ciepła woda: temperatura w zasobniku i zadana, tryb,
- strefy 1-4: temperatura i wilgotność w pokoju, temperatura zadana, tryb,
- temperatura zewnętrzna,
- awaria (tak/nie) i kody błędów,
- opcjonalnie przekazanie każdej wartości do obiektu Grenton.

Lista zależy od tego, co Twój piec i regulator faktycznie udostępniają.

## Najpierw spróbuj bez pieca (symulator)

1. Panel vCLU → **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **Vaillant eBusd** i zatwierdź uprawnienie MQTT.
2. **Konfiguruj** → włącz **Piec testowy (symulator)** → zapisz.
3. **Wykryj**: pojawią się wartości fikcyjnego pieca (`simbai`) i regulatora (`sim700`). Zapisz.

Wartości zmieniają się co 5 s. Co 5 minut na 30 s pojawia się awaria `28`, żeby sprawdzić powiadomienia i automatyzacje.
Symulator nie potrzebuje ebusd ani adaptera.

Po próbach wyłącz symulator, zapisz, usuń wiersze `sim...` i kliknij **Wykryj**.

## Prawdziwy piec

Potrzebujesz:
- adaptera eBUS (zalecany [C6](https://adapter.ebusd.eu/v5-c6/)) podłączonego do zacisków eBUS pieca lub regulatora,
- ebusd (paczki `.deb` z `mqtt1` w nazwie na [stronie wydań](https://github.com/john30/ebusd/releases/latest), jest też obraz Dockera),
- brokera MQTT (np. Mosquitto), z którego korzysta też vCLU.

Przykład `/etc/default/ebusd` (adresy, hasło i sposób podłączenia adaptera wstaw swoje):

```
EBUSD_OPTS="--device=ens:ADRES_ADAPTERA:9999 --scanconfig --mqtthost=ADRES_BROKERA --mqttport=1883 --mqttuser=UZYTKOWNIK --mqttpass=HASLO --mqttjson"
```

Potem w kreatorze: **Wykryj** (trwa do ok. 20 s), popraw nazwy i pomieszczenia, wybierz **Wystaw w vCLU jako**, opcjonalnie wpisz
**Obiekt Grenton**, zapisz.

| Ustawienie | Znaczenie |
|---|---|
| Temat bazowy ebusd | domyślnie `ebusd` (`--mqtttopic`), jeden poziom |
| Priorytet odczytu | 1 = najczęściej, 9 = najrzadziej; domyślnie 3 |
| Pokaż wszystkie komunikaty | lista także wartości spoza katalogu wtyczki |

## W skryptach

```lua
local va = Plugin.getPlugin("@vonxavier/vaillant")
local p = va:value("bai", "WaterPressure", { kind = "number" })
local powrot = va:value("bai", "Status01", { kind = "number", field = "temp_1", index = 1 })

p:onChange(function(new) if new < 1 then print("Niskie ciśnienie: " .. new) end end)
```

Rodzaje (`kind`): `number`, `binary`, `text`, `fault`, `faultcode`.

## Ograniczenia

- Tylko odczyt. Nastawy i tryby planowane są w 0.2.
- Gdy ebusd poda pustą wartość (np. usterka czujnika) albo przestanie działać, w obiekcie zostaje ostatni odczyt.
- Kreator pokazuje najwyżej 400 wartości.

## Problemy

| Objaw | Co zrobić |
|---|---|
| Kreator: „Brak danych z ebusd” | Sprawdź, czy ebusd działa, czy vCLU i ebusd używają tego samego brokera i tego samego tematu bazowego |
| Przy wartości „brak odczytu” | ebusd zna komunikat, ale urządzenie na niego nie odpowiedziało. Kliknij **Wykryj** jeszcze raz |
| Brakuje wartości | Włącz **Pokaż wszystkie komunikaty** |

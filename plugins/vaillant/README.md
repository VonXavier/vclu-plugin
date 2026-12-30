# Vaillant eBusd (@vonxavier/vaillant) 0.2.1

Kocioł lub pompa ciepła **Vaillant** w vCLU, Home Assistancie, HomeKit i Grentonie, przez
[ebusd](https://github.com/john30/ebusd) i MQTT. Działa lokalnie, bez chmury Vaillanta.

```
Vaillant ── eBUS (2 żyły) ── adapter eBUS ── ebusd ── broker MQTT ── vCLU
```

**Ta wersja tylko czyta.** Niczego nie zapisuje do pieca ani regulatora (nie ma nawet uprawnienia do `/set`).

> **Status:** sprawdzona w silniku vCLU z prawdziwym ebusd 26.1 i brokerem MQTT, na testowych telegramach,
> z wbudowanym symulatorem oraz na odczytach z prawdziwego pieca Vaillant z regulatorem 700 (na atrapie vCLU).
> Kreatora i wtyczki w działającym vCLU z prawdziwym piecem jeszcze nie sprawdzono.

## Nowe w 0.2.1

- Pole kreatora **Temat bazowy ebusd** jest teraz wymagane (wpisz np. `ebusd`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Co dostajesz

- ciśnienie wody, temperatury zasilania i powrotu, płomień, pompa,
- ciepła woda: temperatura w zasobniku i zadana, tryb,
- strefy 1-4: temperatura i wilgotność w pokoju, temperatura zadana, tryb,
- temperatura zewnętrzna,
- awaria (tak/nie) i kody błędów,
- uszkodzony czujnik zasilania, powrotu lub ciśnienia (tak/nie, domyślnie nie wystawiany),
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

## Gdzie trafiają wartości

Ustawienie **Gdzie wystawiać wartości** dotyczy wszystkich, a pole **Gdzie wystawić** na liście zmienia je dla jednej.
W aplikacji vCLU i na dashboardach są zawsze.

| Wybór | Home Assistant (MQTT) | Apple Home |
|---|---|---|
| Wszędzie (domyślnie) | tak | tak |
| Aplikacja vCLU i Apple Home | nie | tak |
| Aplikacja vCLU i Home Assistant | tak | nie |
| Tylko aplikacja vCLU i dashboardy | nie | nie |

**Jeśli ebusd sam wysyła piec do Home Assistanta** (opcja `--mqttint`, tak działa dodatek eBUSd), wybierz „Aplikacja vCLU
i Apple Home”. Inaczej wartości będą tam podwójnie. Wtyczka nie wykryje tego sama, bo ebusd nie zostawia o tym
informacji na brokerze.

## Uszkodzony czujnik

Razem z temperaturą lub ciśnieniem ebusd podaje stan czujnika: `ok`, `circuit` (przerwa albo brak czujnika) lub `cutoff`
(zwarcie). Przy `circuit` i `cutoff` liczba obok nie jest pomiarem, zwykle to 116 °C. Wtyczka ją pomija: obiekt nie ma
odczytu i jest niedostępny, a w logu jest ostrzeżenie. Do Grentona i automatyzacji fałszywa liczba nie trafia, zostaje
tam ostatnia prawdziwa. Do alarmu wystaw pozycję „Czujnik … uszkodzony”.

`circuit` nie zawsze oznacza awarię: tak samo wygląda wejście, do którego nic nie podłączono.

## W skryptach

```lua
local va = Plugin.getPlugin("@vonxavier/vaillant")
local p = va:value("bai", "WaterPressure", { kind = "number" })
local powrot = va:value("bai", "Status01", { kind = "number", field = "temp_1", index = 1 })

p:onChange(function(new) if new < 1 then print("Niskie ciśnienie: " .. new) end end)
```

Rodzaje (`kind`): `number`, `binary`, `text`, `fault`, `faultcode`, `sensorfault`.

## Ograniczenia

- Tylko odczyt. Nastawy i tryby planowane są w następnych wersjach.
- Gdy ebusd poda pustą wartość albo przestanie działać, w obiekcie zostaje ostatni odczyt.
- Strefa bez temperatury pokoju i z nastawą 0 °C jest oznaczona „(nieużywana)” i domyślnie nie jest wystawiana.
- Kreator pokazuje najwyżej 400 wartości.

## Problemy

| Objaw | Co zrobić |
|---|---|
| Kreator: „Brak danych z ebusd” | Sprawdź, czy ebusd działa, czy vCLU i ebusd używają tego samego brokera i tego samego tematu bazowego |
| Przy wartości „brak odczytu” | ebusd zna komunikat, ale urządzenie na niego nie odpowiedziało. Kliknij **Wykryj** jeszcze raz |
| Brakuje wartości | Włącz **Pokaż wszystkie komunikaty** |

## Zmiany

- 0.2.0: wybór, gdzie trafiają wartości (całość i pojedyncze); uszkodzony czujnik nie podaje już fałszywej liczby i ma
  własną pozycję; nieużywane strefy nie są wystawiane; ponad 200 wartości nie zatrzymuje modułu. Identyfikatory bez zmian.
  Po aktualizacji kliknij **Wykryj** i zapisz kreator.
- 0.1.0: pierwsza wersja, tylko odczyt.

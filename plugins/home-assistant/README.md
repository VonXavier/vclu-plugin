# Home Assistant

Wciąga encje z Home Assistanta do vCLU jednym kreatorem: wpisujesz adres i token, klikasz **Wykryj**, zaznaczasz
co wystawić w vCLU i (opcjonalnie) do którego obiektu Grenton to podpiąć. Jedno i drugie można łączyć.

Wymagania: vCLU 1.14 lub nowszy i Home Assistant dostępny z vCLU po HTTP (domyślnie port 8123).

> **Status:** wersja wstępna, jeszcze nie sprawdzona na prawdziwym Home Assistancie. Jeśli coś nie działa,
> zajrzyj do **Debug → Logs**.

## Co obsługuje

| Domena w Home Assistancie | Jako co w vCLU |
|---|---|
| `light` | światło: wł./wył., jasność, temperatura barwowa i kolor, o ile je ma |
| `switch`, `input_boolean`, `automation` | przełącznik |
| `cover` | roleta, zasłona, brama: otwórz, zamknij, stop i pozycja 0-100% (0 zamknięta, 100 otwarta) |
| `fan` | wentylator z prędkością 0-100% (bez regulacji: wł./wył.) |
| `climate` | termostat: temperatura, wartość zadana, włączony lub wyłączony, tryb |
| `sensor` | liczba tylko do odczytu, z jednostką i klasą z Home Assistanta; tekst, gdy to nie liczba |
| `binary_sensor` | czujnik tak/nie, ruchu lub obecności (po klasie czujnika) |
| `person`, `device_tracker` | obecność: w domu = 1 |
| `input_number`, `number` | liczba z możliwością ustawienia |
| `select`, `input_select`, `input_text` | tekst (tylko odczyt); ustawisz go ze skryptu |
| `scene`, `script`, `button`, `input_button` | scena, czyli przycisk uruchamiający |

Zamki, alarmy, kamery, odtwarzacze i inne domeny **nie są obsługiwane**: zamki i alarmy celowo, żeby nie trafiły
do Grentona przypadkiem.

## 1. Token w Home Assistancie

**Twój profil** (lewe menu, na dole) → **Bezpieczeństwo** → **Długoterminowe tokeny dostępu** → **Utwórz token**.
Skopiuj go od razu, Home Assistant pokaże go tylko raz. Token daje vCLU dostęp do całego Home Assistanta,
więc najlepiej utwórz osobny, np. o nazwie „vCLU”, który możesz w każdej chwili usunąć.

## 2. Instalacja

1. **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **Home Assistant**.
2. **Konfiguruj**, krok **Ustawienia**: wpisz adres (np. `http://192.168.1.20:8123`) i token, **zapisz**.
   Wtyczka musi być włączona. Gdy masz bardzo dużo encji, w polu **Tylko te domeny** wpisz np. `light,switch,cover,climate`.
3. Krok **Urządzenia**: kliknij **Wykryj**. Pojawią się encje z nazwami i pomieszczeniami z Home Assistanta.
   Przy każdej wybierz **Wystaw w vCLU jako** (albo **Nie wystawiaj**) i ewentualnie wpisz **Obiekt Grenton**.
4. Krok **Kod**: **Zapisz do modułu i przeładuj**.

Teksty i śledzone osoby są na liście, ale domyślnie nie wystawione. Zaznacz je, jeśli ich potrzebujesz.

## Przypisanie do obiektów Grenton (opcjonalnie)

Wpisz ścieżkę obiektu CLU (np. `CLU221010939.DOU0001`), a wtyczka w kodzie modułu zsynchronizuje encję z tym obiektem
przez `bind`. Zmiana w Grentonie (Object Manager, skrypty) steruje encją, a zmiana encji trafia do obiektu.
Na starcie obiekt dostaje stan encji.

- Przełączniki, światła, wentylatory, rolety i liczby do ustawiania synchronizują się w obie strony.
- Czujniki (liczby, tak/nie, obecność) działają w jedną stronę: z Home Assistanta do obiektu Grenton.
- Sceny, termostaty i teksty nie są przypisywane.
- **Typ obiektu Grenton** mówi, jak przeliczyć wartość światła, wentylatora lub rolety. Domyślnie bez przeliczeń:
  światło to ułamek 0-1, wentylator i roleta 0-100% (0 zamknięta). Do wyboru: wł./wył. (0 lub 1), ściemniacz 0-1,
  procenty 0-100 i procenty odwrócone (np. dla rolety, która w Grentonie ma 0 otwarte).
- Wystawienie jest niezależne od przypisania: wybierz **Nie wystawiaj**, jeśli chcesz tylko przypisanie.
- Gdy obiektu o takiej ścieżce nie ma, moduł zapisze to w logu (`print`) i pominie przypisanie.

## Jak to działa

- **Odczyt:** co ustawiony czas (domyślnie 10 s) wtyczka czyta stan wszystkich encji jednym zapytaniem do `/api/states`.
  Po poleceniu stan encji jest czytany od razu, więc zmiana z vCLU widać natychmiast.
- **Sterowanie:** wtyczka wywołuje usługi Home Assistanta (`light.turn_on`, `cover.set_cover_position` i tak dalej).
- **Zmiany w Home Assistancie** (np. włącznik w ścianie) trafiają do vCLU przy najbliższym odczycie, czyli do kilku
  sekund. Na wielkiej instalacji wydłuż odczyt w ustawieniach.
- Pomieszczenia pobiera szablon `area_name()` Home Assistanta. Gdy się nie uda, lista jest bez pomieszczeń.
- Wtyczka działa lokalnie, bez chmury. Uprawnienie sieci domowej obejmuje porty 8123, 80 i 443; przy innym porcie
  zmień je na stronie wtyczek.
- Home Assistant za HTTPS z własnym certyfikatem lub przez zewnętrzny adres wymaga, żeby vCLU ufało certyfikatowi.

## Ręcznie, bez kreatora

```lua
local ha = Plugin.getPlugin("@vonxavier/home-assistant")

local lampa = ha:entity("light.salon")
expose(lampa, "light", { path = "ha.salon", name = "Salon", area = "Salon" })

local temp = ha:entity("sensor.salon_temperatura")
expose(temp, "number", { path = "ha.temp", name = "Temperatura", readonly = true,
    unit = "°C", device_class = "temperature", state_class = "measurement" })

-- encja z synchronizacją do obiektu Grenton
local g = _:get("CLU221010939.DOU0001")
bind(g, lampa, { initial = lampa })
```

Rodzaje (`kind`): `switch`, `light`, `number`, `setpoint`, `binary`, `text`, `cover`, `fan`, `climate`, `scene`.
Bez `kind` wynika z domeny (czujnik `sensor` to liczba, dla tekstu podaj `{ kind = "text" }`).
Każdy obiekt ma `getValue()`, `isOnline()` i `onChange(cb)`. Przełącznik ma ponadto `switchOn()`, `switchOff()`,
`toggle()` i `isOn()`. Światło dodaje `setBrightness(0-100)`, `setColorTemp(kelwiny)` i `setColor(r, g, b)`.
Roleta ma `open()`, `close()`, `stop()` i `setPosition(0-100)`. Wentylator ma `setSpeed(0-100)`, termostat
`setSetpoint(temperatura)`, `switchOn()`, `switchOff()` i `setMode("heat")`, a scena `execute()`.

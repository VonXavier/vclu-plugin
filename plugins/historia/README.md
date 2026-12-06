# Historia (@vonxavier/historia) 0.1.1

Wykresy temperatury, zużycia energii i stanów urządzeń **z miesięcy i lat**. vCLU pamięta tylko około doby,
więc Historia wysyła pomiary do bazy **InfluxDB**, a **Grafana** rysuje z nich wykresy. Wszystko działa na Twoim
serwerze w domu, bez chmury i bez opłat.

Składa się z dwóch części:

- **plugin** (w vCLU) wysyła pomiary wszystkich urządzeń liczbowych (do 300) co minutę,
- **skrypt** (na serwerze) stawia bazę i Grafanę jedną komendą i sam je ustawia.

## Co jest potrzebne

- serwer z Debianem lub Ubuntu, na którym masz konto root (np. ten, na którym działa vCLU),
- plugin **InfluxDB Metrics** w vCLU (Plugins → InfluxDB Metrics → Install) z dostępem do sieci lokalnej.

## Instalacja krok po kroku

**Krok 1. Baza i Grafana.** Na serwerze, jako root, wklej jedną komendę:

```bash
curl -fsSL https://raw.githubusercontent.com/VonXavier/vclu-plugin/main/plugins/historia/install.sh | sudo bash
```

Trwa kilka minut. Na końcu skrypt wypisze **adres, token i adres Grafany**. Zostaw to okno otwarte.
Skrypt możesz uruchomić ponownie, nic nie zepsuje, a dane znów wypisze.

**Krok 2. Plugin w vCLU.** Plugins → **Historia** → Install → **⚙**. Wpisz wartości z kroku 1:
**Adres InfluxDB**, **Token**, **Adres Grafany**. Organizację (`dom`) i bucket (`vclu`) zostaw bez zmian.
Kliknij **Dalej** i **Zapisz do modułu i przeładuj**.

**Krok 3. Sprawdź.** Po minucie otwórz `http://ADRES-SERWERA:3000`. Pierwszy ekran to Grafana
(bez logowania, tylko do odczytu). Wybierz **Dashboards → vCLU historia**, a w polu **Urządzenie** wybierz
np. temperaturę. Wykres pokaże się od chwili uruchomienia, a z dnia na dzień będzie dłuższy.

Nic się nie pojawia? Sprawdź, czy plugin InfluxDB Metrics jest zainstalowany, a adres i token wpisane bez
spacji. W www dash (od wersji 0.12.0) **✏️ Edytuj → Ekran** pokazuje „Historia: wysłano … pomiarów” albo
powód błędu.

## Z www dash

- Karta **Wykres Grafany**: w Grafanie menu panelu → **Share → Link**, skopiuj i wklej w karcie (⚙).
- W szczegółach urządzenia (przytrzymaj kartę) pojawia się przycisk **📊 Historia**, który otwiera wykres tego
  urządzenia z całej historii.
- Karta **Status Historii** pokazuje, ile pomiarów poszło do bazy.

## Wariant z Dockerem

Jeśli wolisz Dockera zamiast skryptu:

```bash
mkdir -p ~/historia/grafana && cd ~/historia
for f in docker-compose.yml grafana/datasource.yaml grafana/dashboards.yaml grafana/vclu.json; do
  curl -fsSL "https://raw.githubusercontent.com/VonXavier/vclu-plugin/main/plugins/historia/$f" -o "$f"
done
printf 'INFLUX_TOKEN=%s\nINFLUX_PASSWORD=%s\n' "$(openssl rand -hex 24)" "$(openssl rand -hex 12)" > .env
docker compose up -d
cat .env
```

Token do kroku 2 to `INFLUX_TOKEN` z pliku `.env`, adres InfluxDB to `http://ADRES-SERWERA:8086`.

## Co jest wysyłane

Każde urządzenie z liczbową wartością (światła i włączniki jako 0/1, temperatury, moc, energia, liczby) jako
punkt `vclu` z polem `value` i znacznikami `path`, `name`, `area`, `type`. Scen, przycisków i tekstów nie wysyłamy.
Nie wysyłamy też nic w chmurę: dane trafiają tylko do bazy pod podanym adresem.

## Własne wykresy

W Grafanie **Dashboards → New → Add visualization**, źródło danych **vclu** jest już dodane. Przykład zapytania
(Flux), podmień ścieżkę urządzenia:

```
from(bucket: "vclu")
  |> range(start: v.timeRangeStart, stop: v.timeRangeStop)
  |> filter(fn: (r) => r._measurement == "vclu" and r._field == "value" and r.path == "salon:temp")
  |> aggregateWindow(every: v.windowPeriod, fn: mean, createEmpty: false)
```

## Bezpieczeństwo

Grafana ma włączony dostęp anonimowy tylko do odczytu, żeby wykresy pokazywały się w www dash bez logowania.
Widzi je każdy w Twojej sieci domowej. **Nie wystawiaj portów 3000 i 8086 do internetu.**

## Zmiany

- 0.1.1: naprawa instalacji w vCLU (komunikat „invalid file name”).
- 0.1.0: pierwsza wersja: wysyłka do InfluxDB, skrypt instalacyjny, gotowy dashboard Grafany, wariant z Dockerem.

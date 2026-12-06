# Historia (@vonxavier/historia) 0.2.2

Wykresy temperatury, zużycia energii i stanów urządzeń **z miesięcy i lat**. vCLU pamięta tylko około doby,
więc Historia wysyła pomiary do bazy **InfluxDB**, a **Grafana** rysuje z nich wykresy. Wszystko działa
na Twoim serwerze w domu, bez chmury i bez opłat. Działa z InfluxDB **1.x** i **2.x**.

Składa się z dwóch części:

- **plugin** (w vCLU) wysyła pomiary wszystkich urządzeń liczbowych (do 300) co minutę,
- **skrypt** (na serwerze) stawia Grafanę z gotowym dashboardem, a jeśli nie masz bazy, to i InfluxDB.

## Zanim zaczniesz: którą bazę masz?

Na serwerze sprawdź: `curl -sI http://127.0.0.1:8086/ping | grep -i version`

| Wynik | Co to znaczy | Idź do |
|---|---|---|
| `X-Influxdb-Version: 1.x` | masz InfluxDB 1.x (np. 1.13) | [Wariant A](#wariant-a-masz-influxdb-1x) |
| `X-Influxdb-Version: 2.x` albo nic | masz 2.x albo nie masz bazy | [Wariant B](#wariant-b-influxdb-2-albo-nie-masz-bazy) |

**Najważniejsze:** InfluxDB 1.x i 2.x różnią się. W 1.x **nie ma tokenów**, zamiast nich jest użytkownik
i hasło, a zamiast „organizacji i bucketa” jest „baza i polityka retencji”. **Nie instaluj InfluxDB 2 obok
działającej 1.x**, bo obie chcą portu 8086. Skrypt wykrywa wersję i sam tego pilnuje.

## Co jest potrzebne zawsze

- serwer z Debianem lub Ubuntu, na którym masz konto root (np. ten, na którym działa vCLU),
- plugin **InfluxDB Metrics** w vCLU (Plugins → InfluxDB Metrics → Install) z dostępem do sieci lokalnej.

## Wariant A: masz InfluxDB 1.x

Potrzebujesz w bazie dwóch kont: jednego **z zapisem** (dla vCLU) i jednego **tylko do odczytu** (dla Grafany).
Jeśli ich nie masz, w konsoli `influx` (jako administrator):

```sql
CREATE DATABASE vclu
CREATE USER vclu WITH PASSWORD 'wymysl-haslo'
GRANT WRITE ON vclu TO vclu
CREATE USER grafana WITH PASSWORD 'wymysl-inne-haslo'
GRANT READ ON vclu TO grafana
```

(Jeśli baza ma własną politykę retencji, np. `two_years`, wpisz ją w kroku 1.)

**Krok 1. Grafana.** Na serwerze, jako root:

```bash
curl -fsSL https://raw.githubusercontent.com/VonXavier/vclu-plugin/main/plugins/historia/install.sh -o install.sh
sudo bash install.sh
```

Skrypt rozpozna 1.x, **zostawi Twoją bazę w spokoju** i zainstaluje tylko Grafanę. Zapyta o: nazwę bazy
(`vclu`), politykę retencji (`autogen` albo np. `two_years`), konto do odczytu (`grafana`) i jego hasło.
Na końcu wypisze, co wpisać w vCLU.

**Krok 2. Plugin w vCLU.** Plugins → **Historia** → Install → **⚙**:

| Pole | Co wpisać |
|---|---|
| Adres InfluxDB | `http://ADRES-SERWERA:8086` |
| Token | `użytkownik:hasło` konta **z zapisem**, np. `vclu:wymysl-haslo` (z dwukropkiem, bez spacji) |
| Organizacja | `dom` (1.x ją ignoruje) |
| Bucket | `baza/polityka`, np. `vclu/autogen` albo `vclu/two_years` |
| Adres Grafany | `http://ADRES-SERWERA:3000` |

Kliknij **Dalej** i **Zapisz do modułu i przeładuj**.

## Wariant B: InfluxDB 2 albo nie masz bazy

**Krok 1. Baza i Grafana.** Na serwerze, jako root, jedna komenda:

```bash
curl -fsSL https://raw.githubusercontent.com/VonXavier/vclu-plugin/main/plugins/historia/install.sh | sudo bash
```

Trwa kilka minut. Skrypt zainstaluje InfluxDB 2 i Grafanę, sam założy organizację, bucket i token oraz gotowy
dashboard. Na końcu wypisze **adres, token i adres Grafany**. Zostaw to okno otwarte.

**Krok 2. Plugin w vCLU.** Plugins → **Historia** → Install → **⚙**. Wpisz wartości wypisane przez skrypt:
**Adres InfluxDB**, **Token**, **Adres Grafany**. Organizację (`dom`) i bucket (`vclu`) zostaw bez zmian.
Kliknij **Dalej** i **Zapisz do modułu i przeładuj**.

Skrypt możesz uruchomić ponownie, nic nie zepsuje, a dane znów wypisze.

## Sprawdź, czy działa

Po minucie otwórz `http://ADRES-SERWERA:3000`. Pierwszy ekran to Grafana (bez logowania, tylko do odczytu).
Wybierz **Dashboards → vCLU historia**, a w polu **Urządzenie** wybierz np. temperaturę. Wykres pokaże się od
chwili uruchomienia, a z dnia na dzień będzie dłuższy.

Nic się nie pojawia? Sprawdź, czy plugin InfluxDB Metrics jest zainstalowany, a adres i token wpisane bez
spacji. W www dash **✏️ Edytuj → Ekran** pokazuje „Historia: wysłano … pomiarów” albo powód błędu.

## Z www dash

www dash używa Historii tak jak listy zakupów: jeśli plugin jest zainstalowany, pojawiają się dodatki, a jeśli
nie, nic się nie zmienia.

- Przytrzymaj kartę urządzenia: w szczegółach jest przycisk **📊 Historia**, który otwiera wykres tego
  urządzenia z całej historii.
- Karta **Wykres Grafany**: w Grafanie menu panelu → **Share → Link**, skopiuj i wklej w karcie (⚙).
- Karta **Status Historii** pokazuje, ile pomiarów poszło do bazy.

## Wariant z Dockerem (tylko InfluxDB 2)

Jeśli wolisz Dockera, a nie masz bazy 1.x:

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
Nic nie idzie w chmurę: dane trafiają tylko do bazy pod podanym adresem.

## Własne wykresy

W Grafanie **Dashboards → New → Add visualization**, źródło danych **vclu** jest już dodane.

InfluxDB 2 (Flux), podmień ścieżkę urządzenia:

```
from(bucket: "vclu")
  |> range(start: v.timeRangeStart, stop: v.timeRangeStop)
  |> filter(fn: (r) => r._measurement == "vclu" and r._field == "value" and r.path == "salon:temp")
  |> aggregateWindow(every: v.windowPeriod, fn: mean, createEmpty: false)
```

InfluxDB 1.x (InfluxQL), podmień politykę i ścieżkę:

```sql
SELECT mean("value") FROM "autogen"."vclu" WHERE $timeFilter AND "path" = 'salon:temp' GROUP BY time($__interval) fill(none)
```

## Bezpieczeństwo

- Grafana ma włączony dostęp anonimowy tylko do odczytu, żeby wykresy pokazywały się w www dash bez logowania.
  Widzi je każdy w Twojej sieci domowej. **Nie wystawiaj portów 3000 i 8086 do internetu.**
- Hasło konta z zapisem jest w ustawieniach pluginu (sekret). Hasło konta Grafany skrypt zapisuje w pliku
  `/etc/default/grafana-server`, dostępnym tylko dla root. Jeśli hasło pokazałeś komuś (np. na zrzucie ekranu),
  zmień je w bazie i w ustawieniach pluginu.

## Zmiany

- 0.2.2: pomija puste tagi (np. urządzenie bez pomieszczenia, `area = ""`). Wcześniej jeden taki obiekt sprawiał, że InfluxDB odrzucał całą paczkę z HTTP 400 („missing tag value”) i nic nie trafiało do bazy. Pusta nazwa zastępowana jest ścieżką obiektu.
- 0.2.1: skrypt sam odczytuje domyślną politykę retencji bazy 1.x (np. two_years) zamiast zakładać autogen; źródło danych Grafany ma unikalną nazwę i uid (vclu-historia / vclu-historia-influx), więc nie koliduje z Twoimi i nie przejmuje domyślnego. Stare źródło „vclu” z 0.2.0 zostaje w Grafanie nietknięte, możesz je usunąć ręcznie.
- 0.2.0: obsługa InfluxDB 1.x (skrypt wykrywa wersję, nie instaluje InfluxDB 2 obok 1.x; dashboard w InfluxQL).
- 0.1.1: naprawa instalacji w vCLU (komunikat „invalid file name”).
- 0.1.0: pierwsza wersja: wysyłka do InfluxDB, skrypt instalacyjny, gotowy dashboard Grafany, wariant z Dockerem.

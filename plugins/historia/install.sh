#!/usr/bin/env bash
# Historia dla vCLU: Grafana z gotowym dashboardem i (jeśli trzeba) InfluxDB 2. Debian/Ubuntu, jako root, bez Dockera.
# Wykrywa InfluxDB, który już masz:
#   1.x   - zostaje, skrypt instaluje tylko Grafanę (dashboard w InfluxQL, odczyt kontem tylko do odczytu)
#   2.x/brak - skrypt instaluje i konfiguruje InfluxDB 2 oraz Grafanę (dashboard w Flux)
# Można uruchamiać ponownie.
set -euo pipefail

BASE="${HISTORIA_BASE:-https://raw.githubusercontent.com/VonXavier/vclu-plugin/main/plugins/historia}"
ROOT="${HISTORIA_ROOT:-}"     # tylko do testów
DRY="${HISTORIA_DRY:-}"       # tylko do testów: pomija pakiety i usługi
ORG=dom
BUCKET=vclu
STATE="$ROOT/root/vclu-historia.txt"
ENVFILE="$ROOT/etc/default/grafana-server"

step() { if [ -z "$DRY" ]; then "$@"; fi; }
esc() { printf '%s' "$1" | sed 's/[\\"]/\\&/g'; }

if [ -z "$DRY" ]; then
  if [ "$(id -u)" -ne 0 ]; then echo "Uruchom jako root: sudo bash install.sh"; exit 1; fi
  if ! command -v apt-get >/dev/null; then echo "Ten skrypt działa na Debianie i Ubuntu (apt)."; exit 1; fi
  if ! command -v systemctl >/dev/null; then echo "Potrzebny systemd."; exit 1; fi
fi

# --- jaki InfluxDB już jest
VER="${HISTORIA_FAKE_VERSION:-}"
if [ -z "$VER" ] && [ -z "$DRY" ]; then
  VER="$(curl -sI --max-time 3 http://127.0.0.1:8086/ping 2>/dev/null | tr -d '\r' | awk -F': ' 'tolower($1)=="x-influxdb-version"{print $2}')"
fi
case "$VER" in
  1.*) MODE=v1 ;;
  *)   MODE=v2 ;;
esac
if [ "$MODE" = v1 ]; then echo "Wykryto InfluxDB $VER: zostaje, instaluję tylko Grafanę."; fi

ask() { # zmienna, pytanie, domyślna
  local var="$1" q="$2" def="${3:-}"
  local val="${!var:-}"
  if [ -z "$val" ] && [ -z "$DRY" ] && [ -r /dev/tty ]; then
    read -r -p "$q${def:+ [$def]}: " val </dev/tty
  fi
  val="${val:-$def}"
  [ -n "$val" ] || { echo "Brak wartości: $q. Podaj ją w zmiennej $var."; exit 1; }
  printf -v "$var" '%s' "$val"
}

if [ "$MODE" = v1 ]; then
  ask INFLUX_DB "Nazwa bazy InfluxDB (database)" "vclu"
  ask INFLUX_USER "Konto do ODCZYTU dla Grafany (użytkownik)" "grafana"
  if [ -z "${INFLUX_PASS:-}" ] && [ -z "$DRY" ] && [ -r /dev/tty ]; then
    read -r -s -p "Hasło tego konta: " INFLUX_PASS </dev/tty; echo
  fi
  [ -n "${INFLUX_PASS:-}" ] || { echo "Brak hasła. Podaj je w zmiennej INFLUX_PASS."; exit 1; }
  # domyślna polityka retencji bazy (u każdego może się nazywać inaczej, np. two_years)
  if [ -z "${INFLUX_RP:-}" ]; then
    RPJSON="${HISTORIA_FAKE_RP_JSON:-}"
    if [ -z "$RPJSON" ] && [ -z "$DRY" ]; then
      RPJSON="$(curl -s -G --user "$INFLUX_USER:$INFLUX_PASS" --data-urlencode "q=SHOW RETENTION POLICIES" \
        --data-urlencode "db=$INFLUX_DB" http://127.0.0.1:8086/query || true)"
    fi
    DEFRP="$(printf '%s' "$RPJSON" | grep -o '\["[A-Za-z0-9_]*",[^]]*,true\]' | head -n1 | sed 's/^\["\([A-Za-z0-9_]*\)".*/\1/')"
    [ -z "$DEFRP" ] || echo "Domyślna polityka retencji bazy $INFLUX_DB: $DEFRP"
  fi
  ask INFLUX_RP "Polityka retencji (retention policy)" "${DEFRP:-autogen}"
  for v in "$INFLUX_DB" "$INFLUX_RP"; do
    printf '%s' "$v" | grep -Eq '^[A-Za-z0-9_]+$' || { echo "Nazwa bazy i polityki: tylko litery, cyfry i _."; exit 1; }
  done
  if [ -z "$DRY" ]; then
    code="$(curl -s -o /dev/null -w '%{http_code}' -G --user "$INFLUX_USER:$INFLUX_PASS" \
      --data-urlencode "q=SHOW TAG VALUES FROM \"$INFLUX_RP\".\"vclu\" WITH KEY = \"path\"" \
      --data-urlencode "db=$INFLUX_DB" http://127.0.0.1:8086/query || true)"
    [ "$code" = 200 ] || { echo "InfluxDB odrzucił konto $INFLUX_USER (kod $code). Sprawdź użytkownika, hasło i nazwę bazy."; exit 1; }
  fi
fi

echo "== 1/4 Pakiety"
export DEBIAN_FRONTEND=noninteractive
step apt-get update -qq
step apt-get install -y -qq curl gnupg wget openssl ca-certificates apt-transport-https >/dev/null
step mkdir -p /etc/apt/keyrings

if [ "$MODE" = v2 ] && [ ! -f "$ROOT/etc/apt/sources.list.d/influxdata.list" ]; then
  step curl -fsSL -o /tmp/influxdata-archive.key https://repos.influxdata.com/influxdata-archive.key
  if [ -z "$DRY" ]; then
    gpg --show-keys --with-fingerprint --with-colons /tmp/influxdata-archive.key 2>&1 \
      | grep -q '^fpr::*24C975CBA61A024EE1B631787C3D57159FC2F927:$' \
      || { echo "Klucz InfluxData ma zły odcisk, przerywam."; exit 1; }
    gpg --dearmor < /tmp/influxdata-archive.key > /etc/apt/keyrings/influxdata-archive.gpg
    echo 'deb [signed-by=/etc/apt/keyrings/influxdata-archive.gpg] https://repos.influxdata.com/debian stable main' \
      > /etc/apt/sources.list.d/influxdata.list
  fi
fi
if [ ! -f "$ROOT/etc/apt/sources.list.d/grafana.list" ] && [ -z "$DRY" ]; then
  wget -q -O /etc/apt/keyrings/grafana.asc https://apt.grafana.com/gpg-full.key
  chmod 644 /etc/apt/keyrings/grafana.asc
  echo 'deb [signed-by=/etc/apt/keyrings/grafana.asc] https://apt.grafana.com stable main' > /etc/apt/sources.list.d/grafana.list
fi
step apt-get update -qq
if [ "$MODE" = v2 ]; then
  step apt-get install -y -qq influxdb2 influxdb2-cli grafana >/dev/null
else
  step apt-get install -y -qq grafana >/dev/null
fi

if [ "$MODE" = v2 ]; then
  echo "== 2/4 InfluxDB 2"
  step systemctl enable --now influxdb >/dev/null 2>&1
  if [ -z "$DRY" ]; then
    for _ in $(seq 1 30); do curl -fs http://127.0.0.1:8086/health >/dev/null 2>&1 && break; sleep 1; done
    curl -fs http://127.0.0.1:8086/health >/dev/null || { echo "InfluxDB nie odpowiada na porcie 8086."; exit 1; }
  fi
  if [ -f "$STATE" ]; then
    # shellcheck disable=SC1090
    . "$STATE"
  else
    TOKEN="$(openssl rand -hex 24)"
    PASSWORD="$(openssl rand -hex 12)"
    if [ -n "$DRY" ] || influx setup --username admin --password "$PASSWORD" --org "$ORG" --bucket "$BUCKET" \
         --token "$TOKEN" --retention 0 --force >/dev/null 2>&1; then
      mkdir -p "$(dirname "$STATE")"
      ( umask 077; printf 'TOKEN=%s\nPASSWORD=%s\n' "$TOKEN" "$PASSWORD" > "$STATE" )
    else
      echo "InfluxDB był już skonfigurowany ręcznie. Wpisz jego token (Load Data → API Tokens) do pliku $STATE"
      echo "w dwóch liniach: TOKEN=... i PASSWORD=... i uruchom skrypt jeszcze raz."
      exit 1
    fi
  fi
else
  echo "== 2/4 InfluxDB $VER zostaje bez zmian"
fi

echo "== 3/4 Grafana: źródło danych i dashboard"
mkdir -p "$ROOT/etc/grafana/provisioning/datasources" "$ROOT/etc/grafana/provisioning/dashboards" "$ROOT/var/lib/grafana/dashboards"
curl -fsSL "$BASE/grafana/dashboards.yaml" -o "$ROOT/etc/grafana/provisioning/dashboards/vclu.yaml"
if [ "$MODE" = v2 ]; then
  curl -fsSL "$BASE/grafana/datasource.yaml" -o "$ROOT/etc/grafana/provisioning/datasources/vclu.yaml"
  curl -fsSL "$BASE/grafana/vclu.json" -o "$ROOT/var/lib/grafana/dashboards/vclu.json"
else
  cat > "$ROOT/etc/grafana/provisioning/datasources/vclu.yaml" <<'YAML'
apiVersion: 1
deleteDatasources:
  - name: vclu-historia
    orgId: 1
datasources:
  - name: vclu-historia
    uid: vclu-historia-influx
    type: influxdb
    access: proxy
    url: $__env{INFLUX_URL}
    user: $__env{INFLUX_USER}
    isDefault: false
    jsonData:
      dbName: $__env{INFLUX_DB}
      httpMode: GET
    secureJsonData:
      password: $__env{INFLUX_PASS}
YAML
  curl -fsSL "$BASE/grafana/vclu-influxql.json" | sed "s/__RP__/$INFLUX_RP/g" > "$ROOT/var/lib/grafana/dashboards/vclu.json"
fi
step chown -R grafana:grafana /var/lib/grafana/dashboards

echo "== 4/4 Grafana: osadzanie w www dash, dostęp tylko do odczytu, start"
mkdir -p "$(dirname "$ENVFILE")"
touch "$ENVFILE"
sed -i '/^INFLUX_\(URL\|ORG\|BUCKET\|TOKEN\|DB\|USER\|PASS\)=/d;/^GF_SECURITY_ALLOW_EMBEDDING=/d;/^GF_AUTH_ANONYMOUS_/d' "$ENVFILE"
{
  echo 'INFLUX_URL=http://127.0.0.1:8086'
  if [ "$MODE" = v2 ]; then
    echo "INFLUX_ORG=$ORG"
    echo "INFLUX_BUCKET=$BUCKET"
    echo "INFLUX_TOKEN=$TOKEN"
  else
    echo "INFLUX_DB=$INFLUX_DB"
    echo "INFLUX_USER=$INFLUX_USER"
    echo "INFLUX_PASS=\"$(esc "$INFLUX_PASS")\""
  fi
  echo 'GF_SECURITY_ALLOW_EMBEDDING=true'
  echo 'GF_AUTH_ANONYMOUS_ENABLED=true'
  echo 'GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer'
} >> "$ENVFILE"
chmod 600 "$ENVFILE"
step systemctl enable grafana-server >/dev/null 2>&1
step systemctl restart grafana-server

IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
IP="${IP:-ADRES-SERWERA}"
if [ "$MODE" = v2 ]; then
cat <<MSG

GOTOWE. Wpisz to w vCLU: Plugins → Historia → ⚙

  Adres InfluxDB : http://$IP:8086
  Token          : $TOKEN
  Organizacja    : $ORG
  Bucket         : $BUCKET
  Adres Grafany  : http://$IP:3000

Hasło administratora InfluxDB (panel http://$IP:8086, użytkownik admin): $PASSWORD
Dane zapisane też w pliku $STATE (tylko root).
MSG
else
cat <<MSG

GOTOWE. Wpisz to w vCLU: Plugins → Historia → ⚙

  Adres InfluxDB : http://$IP:8086
  Token          : użytkownik:hasło konta Z ZAPISEM do bazy $INFLUX_DB (np. vclu:haslo), nie konta Grafany
  Organizacja    : dom
  Bucket         : $INFLUX_DB/$INFLUX_RP
  Adres Grafany  : http://$IP:3000
MSG
fi
cat <<MSG

Grafana pokazuje wykresy każdemu w Twojej sieci domowej (tylko odczyt). Nie wystawiaj portów 3000 i 8086 do internetu.
MSG

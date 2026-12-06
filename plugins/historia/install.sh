#!/usr/bin/env bash
# Historia dla vCLU: instaluje InfluxDB 2 i Grafanę (Debian/Ubuntu, bez Dockera), zakłada organizację,
# bucket i token oraz gotowy dashboard. Uruchom jako root; można uruchamiać ponownie.
set -euo pipefail

BASE="${HISTORIA_BASE:-https://raw.githubusercontent.com/VonXavier/vclu-plugin/main/plugins/historia}"
ORG=dom
BUCKET=vclu
STATE=/root/vclu-historia.txt

if [ "$(id -u)" -ne 0 ]; then echo "Uruchom jako root: sudo bash install.sh"; exit 1; fi
if ! command -v apt-get >/dev/null; then echo "Ten skrypt działa na Debianie i Ubuntu (apt)."; exit 1; fi
if [ -d /run/systemd/system ] || command -v systemctl >/dev/null; then :; else echo "Potrzebny systemd."; exit 1; fi

echo "== 1/5 Pakiety"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl gnupg wget openssl ca-certificates apt-transport-https >/dev/null
mkdir -p /etc/apt/keyrings

if [ ! -f /etc/apt/sources.list.d/influxdata.list ]; then
  curl -fsSL -o /tmp/influxdata-archive.key https://repos.influxdata.com/influxdata-archive.key
  gpg --show-keys --with-fingerprint --with-colons /tmp/influxdata-archive.key 2>&1 \
    | grep -q '^fpr::*24C975CBA61A024EE1B631787C3D57159FC2F927:$' \
    || { echo "Klucz InfluxData ma zły odcisk, przerywam."; exit 1; }
  gpg --dearmor < /tmp/influxdata-archive.key > /etc/apt/keyrings/influxdata-archive.gpg
  echo 'deb [signed-by=/etc/apt/keyrings/influxdata-archive.gpg] https://repos.influxdata.com/debian stable main' \
    > /etc/apt/sources.list.d/influxdata.list
fi
if [ ! -f /etc/apt/sources.list.d/grafana.list ]; then
  wget -q -O /etc/apt/keyrings/grafana.asc https://apt.grafana.com/gpg-full.key
  chmod 644 /etc/apt/keyrings/grafana.asc
  echo 'deb [signed-by=/etc/apt/keyrings/grafana.asc] https://apt.grafana.com stable main' > /etc/apt/sources.list.d/grafana.list
fi
apt-get update -qq
apt-get install -y -qq influxdb2 influxdb2-cli grafana >/dev/null

echo "== 2/5 InfluxDB"
systemctl enable --now influxdb >/dev/null 2>&1
for _ in $(seq 1 30); do
  curl -fs http://127.0.0.1:8086/health >/dev/null 2>&1 && break
  sleep 1
done
curl -fs http://127.0.0.1:8086/health >/dev/null || { echo "InfluxDB nie odpowiada na porcie 8086."; exit 1; }

if [ -f "$STATE" ]; then
  # shellcheck disable=SC1090
  . "$STATE"
else
  TOKEN="$(openssl rand -hex 24)"
  PASSWORD="$(openssl rand -hex 12)"
  if influx setup --username admin --password "$PASSWORD" --org "$ORG" --bucket "$BUCKET" \
       --token "$TOKEN" --retention 0 --force >/dev/null 2>&1; then
    umask 077
    printf 'TOKEN=%s\nPASSWORD=%s\n' "$TOKEN" "$PASSWORD" > "$STATE"
  else
    echo "InfluxDB był już skonfigurowany ręcznie. Wpisz jego token (Load Data → API Tokens) do pliku $STATE"
    echo "w dwóch liniach: TOKEN=... i PASSWORD=... i uruchom skrypt jeszcze raz."
    exit 1
  fi
fi

echo "== 3/5 Grafana: źródło danych i dashboard"
mkdir -p /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards /var/lib/grafana/dashboards
curl -fsSL "$BASE/grafana/datasource.yaml" -o /etc/grafana/provisioning/datasources/vclu.yaml
curl -fsSL "$BASE/grafana/dashboards.yaml" -o /etc/grafana/provisioning/dashboards/vclu.yaml
curl -fsSL "$BASE/grafana/vclu.json" -o /var/lib/grafana/dashboards/vclu.json
chown -R grafana:grafana /var/lib/grafana/dashboards

echo "== 4/5 Grafana: osadzanie w www dash i dostęp tylko do odczytu"
ENVFILE=/etc/default/grafana-server
touch "$ENVFILE"
sed -i '/^INFLUX_\(URL\|ORG\|BUCKET\|TOKEN\)=/d;/^GF_SECURITY_ALLOW_EMBEDDING=/d;/^GF_AUTH_ANONYMOUS_/d' "$ENVFILE"
{
  echo "INFLUX_URL=http://127.0.0.1:8086"
  echo "INFLUX_ORG=$ORG"
  echo "INFLUX_BUCKET=$BUCKET"
  echo "INFLUX_TOKEN=$TOKEN"
  echo "GF_SECURITY_ALLOW_EMBEDDING=true"
  echo "GF_AUTH_ANONYMOUS_ENABLED=true"
  echo "GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer"
} >> "$ENVFILE"
chmod 600 "$ENVFILE"

echo "== 5/5 Uruchamianie"
systemctl enable grafana-server >/dev/null 2>&1
systemctl restart grafana-server

IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
IP="${IP:-ADRES-SERWERA}"
cat <<MSG

GOTOWE. Wpisz to w vCLU: Plugins → Historia → ⚙

  Adres InfluxDB : http://$IP:8086
  Token          : $TOKEN
  Organizacja    : $ORG
  Bucket         : $BUCKET
  Adres Grafany  : http://$IP:3000

Hasło administratora InfluxDB (panel http://$IP:8086, użytkownik admin): $PASSWORD
Dane zapisane też w pliku $STATE (tylko root). Grafana pokazuje wykresy każdemu w Twojej sieci domowej,
nie wystawiaj jej do internetu.
MSG

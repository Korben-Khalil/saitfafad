#!/usr/bin/env bash
set -euo pipefail

project=/srv/fasadstudio-review
runtime="$project/runtime/node-v24.23.0/bin/node"
unit=/etc/systemd/system/fasadstudio-review.service
config="$project/.env"
domain=${1:-fasadstudio.pro}
if [[ "$EUID" != 0 || ! "$domain" =~ ^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}$ ]]; then
  printf '%s\n' 'Запустите от root и укажите имя домена без https://.' >&2
  exit 1
fi
test -x "$runtime"
test -f "$project/site/index.html"
test -f "$project/server/inquiries.mjs"
test -f "$project/package.json"
chmod a+r "$project/package.json"
if systemctl is-active --quiet fasadstudio-review; then
  grep -Fxq "SITE_URL=https://$domain/" "$config" || { printf '%s\n' 'Сервис уже работает с другим доменом.' >&2; exit 1; }
  systemctl is-active fasadstudio-review
  exit
fi
if ss -H -ltn 'sport = :4201' | grep -q .; then
  printf '%s\n' 'Порт 4201 занят другой службой. Изменений нет.' >&2
  exit 1
fi

scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cat > "$scratch/unit" <<UNIT
[Unit]
Description=Fasad Studio inquiry API
After=network.target

[Service]
Type=simple
DynamicUser=true
User=fasadstudio-review
WorkingDirectory=$project
EnvironmentFile=$config
ExecStart=$runtime $project/server/inquiries.mjs
Restart=on-failure
RestartSec=3
StateDirectory=fasadstudio-review
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict

[Install]
WantedBy=multi-user.target
UNIT
if [[ -e "$unit" ]] && ! cmp -s "$scratch/unit" "$unit"; then
  printf '%s\n' 'Уже существует другой файл службы. Изменений нет.' >&2
  exit 1
fi
if [[ -e "$config" ]]; then
  grep -Fxq "SITE_URL=https://$domain/" "$config"
  grep -Fxq 'INQUIRY_PORT=4201' "$config"
else
  umask 077
  cat > "$config" <<ENV
SITE_URL=https://$domain/
INQUIRY_DB=/var/lib/fasadstudio-review/inquiries.sqlite
INQUIRY_RATE_KEY=$(openssl rand -hex 32)
INQUIRY_PORT=4201
INQUIRY_TRUST_PROXY=0
INQUIRY_EMAIL=fasadkrovlyapro@gmail.com
ENV
fi
chmod 600 "$config"
chmod a+rX "$project"
chmod -R a+rX "$project/runtime"
chmod -R a+rX "$project/site" "$project/server"
install -m 644 "$scratch/unit" "$unit"
systemctl daemon-reload
systemctl enable --now fasadstudio-review
for attempt in {1..20}; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:4201/api/inquiries || true)
  if [[ "$code" == 405 ]]; then
    printf '%s\n' 'Обработчик заявок запущен на 127.0.0.1:4201. Проверка API: HTTP 405 (принимает POST).'
    exit
  fi
  sleep 1
done
systemctl --no-pager -l status fasadstudio-review
exit 1

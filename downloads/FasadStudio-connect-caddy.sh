#!/usr/bin/env bash
set -euo pipefail

domain=facadstudio.pro
config=/etc/caddy/Caddyfile
site=/srv/fasadstudio-review/site
marker='# FASADSTUDIO MAIN SITE'

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

[[ $(id -u) == 0 ]] || fail 'Запустите скрипт от root.'
[[ -f $config && ! -L $config ]] || fail "Проверьте путь к конфигурации Caddy: $config"
[[ -s $site/index.html ]] || fail "Главная страница не найдена: $site/index.html"
systemctl is-active --quiet caddy || fail 'Служба Caddy не запущена.'
api_status=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:4201/api/inquiries)
[[ $api_status == 405 ]] || fail "Проверка API вернула HTTP $api_status. Ожидался HTTP 405."

site_block=$(cat <<'CADDY'
# FASADSTUDIO MAIN SITE
facadstudio.pro {
    handle /api/inquiries {
        reverse_proxy 127.0.0.1:4201 {
            header_up X-Real-IP {remote_host}
        }
    }

    handle {
        root * /srv/fasadstudio-review/site
        file_server
    }
}
# END FASADSTUDIO MAIN SITE
CADDY
)

if grep -Fq -- "$domain" "$config"; then
    existing_block=$(sed -n '/^# FASADSTUDIO MAIN SITE$/,/^# END FASADSTUDIO MAIN SITE$/p' "$config")
    [[ $existing_block == "$site_block" ]] || fail "В $config уже есть настройки для $domain. Нужна проверка существующего блока."
    caddy validate --config "$config" --adapter caddyfile
    systemctl reload caddy
    printf 'Caddy уже настроен для https://%s/\n' "$domain"
    exit 0
fi
if grep -Fq -- "$marker" "$config"; then
    fail "Найдена незавершённая настройка в $config."
fi

candidate=$(mktemp /etc/caddy/.fasadstudio.XXXXXXXX)
trap 'rm -f -- "$candidate"' EXIT
cp --preserve=mode,ownership -- "$config" "$candidate"
printf '\n\n%s\n' "$site_block" >> "$candidate"
caddy validate --config "$candidate" --adapter caddyfile

backup=$(mktemp /etc/caddy/Caddyfile.before-fasadstudio.XXXXXXXX)
cp --preserve=mode,ownership -- "$config" "$backup"
# Refuse to replace an edit made while validation was running.
(
    cat -- "$backup"
    printf '\n\n%s\n' "$site_block"
) | cmp -s -- "$candidate" - || fail "$config изменился во время проверки. Запустите скрипт снова."
mv -T -- "$candidate" "$config"

if ! systemctl reload caddy; then
    cp --preserve=mode,ownership -- "$backup" "$candidate"
    mv -T -- "$candidate" "$config"
    if systemctl reload caddy; then
        fail "Caddy не применил новые настройки. Прежняя конфигурация восстановлена из $backup."
    fi
    fail "Файл конфигурации восстановлен из $backup. Проверьте службу: journalctl -u caddy -n 25 --no-pager"
fi

printf 'Caddy настроен для https://%s/\nРезервная копия: %s\n' "$domain" "$backup"

#!/usr/bin/env bash
set -euo pipefail

domain=fasadstudio.pro
previous_domain=facadstudio.pro
config=/etc/caddy/Caddyfile
project=/srv/fasadstudio-review
site=$project/site
marker='# FASADSTUDIO MAIN SITE'

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

[[ $(id -u) == 0 ]] || fail 'Запустите скрипт от root.'
[[ -f $config && ! -L $config ]] || fail "Проверьте путь к конфигурации Caddy: $config"
[[ -s $site/index.html ]] || fail "Главная страница не найдена: $site/index.html"
systemctl is-active --quiet caddy || fail 'Служба Caddy не запущена.'

site_block=$(cat <<'CADDY'
# FASADSTUDIO MAIN SITE
fasadstudio.pro {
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

original_hash=$(sha256sum -- "$config")
existing_block=$(sed -n '/^# FASADSTUDIO MAIN SITE$/,/^# END FASADSTUDIO MAIN SITE$/p' "$config")
previous_block=${site_block/"$domain"/"$previous_domain"}
if [[ -n $existing_block && $existing_block != "$site_block" && $existing_block != "$previous_block" ]]; then
    fail "Найдена неизвестная конфигурация в блоке FASADSTUDIO MAIN SITE."
fi
if [[ $existing_block != "$site_block" ]] && grep -Fq -- "$domain" "$config"; then
    fail "В $config уже есть настройки для $domain. Нужна проверка существующего блока."
fi

candidate=$(mktemp /etc/caddy/.fasadstudio.XXXXXXXX)
trap 'rm -f -- "$candidate"' EXIT
cp --preserve=mode,ownership -- "$config" "$candidate"
if [[ $existing_block == "$previous_block" ]]; then
    sed -i -- "/^# FASADSTUDIO MAIN SITE$/,/^# END FASADSTUDIO MAIN SITE$/s/facadstudio[.]pro/fasadstudio.pro/" "$candidate"
elif [[ -z $existing_block ]]; then
    printf '\n\n%s\n' "$site_block" >> "$candidate"
fi
caddy validate --config "$candidate" --adapter caddyfile

python3 - "$project" "$previous_domain" "$domain" <<'PYTHON'
import os
from pathlib import Path
import shutil
import stat
import sys
import tempfile

project = Path(sys.argv[1])
previous = sys.argv[2].encode()
domain = sys.argv[3].encode()
env_path = project / ".env"
env = env_path.read_bytes()
url_prefix = b"SITE_URL=https://"
site_urls = [line for line in env.splitlines() if line.startswith(b"SITE_URL=")]
if site_urls not in ([url_prefix + previous + b"/"], [url_prefix + domain + b"/"]):
    sys.exit("Проверьте значение SITE_URL в .env. Остальные параметры могут содержать секреты.")

site = project / "site"
paths = [
    env_path,
    project / "server/inquiries.mjs",
    site / "sitemap.xml",
    site / "robots.txt",
    *site.rglob("*.html"),
]
backup = None
updated = 0
for path in paths:
    if path.is_symlink() or not path.is_file():
        continue
    old = path.read_bytes()
    if path == env_path:
        old_url = url_prefix + previous + b"/"
        new_url = url_prefix + domain + b"/"
        new = b"".join(
            new_url + line[len(old_url):] if line.rstrip(b"\r\n") == old_url else line
            for line in old.splitlines(keepends=True)
        )
    else:
        new = old.replace(previous, domain)
    if new == old:
        continue
    if backup is None:
        backup = Path(tempfile.mkdtemp(prefix="domain-backup.", dir=project))
        print(f"Резервная копия файлов сайта и API: {backup}", flush=True)
    backup_path = backup / path.relative_to(project)
    backup_path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, backup_path)
    info = path.stat()
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        temp_path = Path(temp.name)
        try:
            temp.write(new)
            temp.flush()
            os.fchown(temp.fileno(), info.st_uid, info.st_gid)
            os.fchmod(temp.fileno(), stat.S_IMODE(info.st_mode))
            os.replace(temp_path, path)
        finally:
            temp_path.unlink(missing_ok=True)
    updated += 1

print(f"Обновлено файлов с адресом сайта: {updated}")
PYTHON

systemctl restart fasadstudio-review
api_status=
for attempt in {1..10}; do
    api_status=$(curl -s --max-time 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:4201/api/inquiries || true)
    [[ $api_status == 405 ]] && break
    sleep 1
done
[[ $api_status == 405 ]] || fail "API не ответил HTTP 405. Проверьте: journalctl -u fasadstudio-review -n 25 --no-pager"

[[ $(sha256sum -- "$config") == "$original_hash" ]] || fail "$config изменился во время проверки. Запустите скрипт снова."
if cmp -s -- "$candidate" "$config"; then
    systemctl reload caddy
    printf 'Caddy уже настроен для https://%s/\n' "$domain"
    exit 0
fi
backup=$(mktemp /etc/caddy/Caddyfile.before-fasadstudio.XXXXXXXX)
cp --preserve=mode,ownership -- "$config" "$backup"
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

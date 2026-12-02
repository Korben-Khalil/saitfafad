#!/usr/bin/env bash
set -euo pipefail

project=${1:-/srv/fasadstudio-review}
version=v24.23.0
runtime="$project/runtime/node-$version"
archive="node-$version-linux-x64.tar.xz"
checksum=2fc22187ff0f84142061112bb34fa8e1f5161172f0735b8aa98ba45917fa2369

if [[ $(uname -m) != x86_64 || ! -f "$project/site/index.html" || ! -f "$project/package-lock.json" ]]; then
  printf '%s\n' 'Проверьте, что сборка распакована в каталог предпросмотра на сервере x86_64.' >&2
  exit 1
fi

mkdir -p "$project/runtime"
scratch=$(mktemp -d "$project/runtime/.runtime-install.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

if [[ ! -x "$runtime/bin/node" ]]; then
  curl -fL --retry 2 -o "$scratch/$archive" "https://nodejs.org/dist/$version/$archive"
  printf '%s  %s\n' "$checksum" "$scratch/$archive" | sha256sum --check
  mkdir "$scratch/node"
  tar --no-same-owner -xJf "$scratch/$archive" --strip-components=1 -C "$scratch/node"
  test "$("$scratch/node/bin/node" --version)" = "$version"
  mv -T -- "$scratch/node" "$runtime"
fi
chmod 755 "$project/runtime" "$runtime"

mail="$project/server/node_modules/nodemailer"
if [[ ! -f "$mail/package.json" ]]; then
  mail_checksum=77b91f15f4bfb51e0071af9206f45a43e31728dbfb77626245ee53c5a45c153fe460c8781863e75bd68a92c4c812fc846c0eddffb1d8584e183c3107c73263fe
  curl -fL --retry 2 -o "$scratch/nodemailer.tgz" https://registry.npmjs.org/nodemailer/-/nodemailer-10.6.1.tgz
  printf '%s  %s\n' "$mail_checksum" "$scratch/nodemailer.tgz" | sha512sum --check
  mkdir -p "$project/server/node_modules" "$scratch/nodemailer"
  tar --no-same-owner -xzf "$scratch/nodemailer.tgz" --strip-components=1 -C "$scratch/nodemailer"
  mv -T -- "$scratch/nodemailer" "$mail"
fi
chmod 755 "$project/server/node_modules" "$mail"

export PATH="$runtime/bin:$PATH"
test "$(node --version)" = "$version"
cd "$project"
node --input-type=module -e 'await import("./server/notifications.mjs"); await import("node:sqlite");'
printf '\nВерсия Node.js для сайта\n'
node --version
printf '\nПорты, которые слушает сервер\n'
ss -ltn

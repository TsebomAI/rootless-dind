#!/usr/bin/env bash
# Установка AppArmor-профиля "rootless-dind" на хост.
# Запускать от root:  sudo ./apparmor/install.sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
	echo "Нужны права root: sudo $0" >&2
	exit 1
fi

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/rootless-dind"
DST=/etc/apparmor.d/containers/rootless-dind

if ! command -v apparmor_parser >/dev/null 2>&1; then
	echo "apparmor_parser не найден — AppArmor не установлен?" >&2
	exit 1
fi

install -D -m 0644 "$SRC" "$DST"
apparmor_parser -r -W "$DST"

echo "Профиль загружен. Проверка:"
if command -v aa-status >/dev/null 2>&1; then
	aa-status 2>/dev/null | grep -i "rootless-dind" || echo "  (aa-status не показал профиль — проверьте вручную)"
fi
echo "Готово. Теперь: docker compose up -d"
#!/usr/bin/env bash
# Проверка хоста (read-only) для запуска rootless-dind контейнера.
# Ничего не меняет — только печатает результаты и рекомендации.
set -u

OK="  [ OK ]"
WARN=" [WARN]"
FAIL=" [FAIL]"

echo "== Проверка хоста для rootless-dind =="

# 1) user namespaces: user.max_user_namespaces > 0
if [ -r /proc/sys/user/max_user_namespaces ]; then
	v="$(cat /proc/sys/user/max_user_namespaces)"
	case "$v" in
		''|*[!0-9]*) printf '%s user.max_user_namespaces: неожиданное значение "%s"\n' "$WARN" "$v" ;;
		0) printf '%s user.max_user_namespaces = 0 — user namespaces отключены.\n     Исправление: sudo sysctl user.max_user_namespaces=28633\n' "$FAIL" ;;
		*) printf '%s user.max_user_namespaces = %s\n' "$OK" "$v" ;;
	esac
else
	printf '%s user.max_user_namespaces: файл не найден (старое ядро?)\n' "$WARN"
fi

# 2) патч Debian/Ubuntu: kernel.unprivileged_userns_clone = 1
if [ -r /proc/sys/kernel/unprivileged_userns_clone ]; then
	v="$(cat /proc/sys/kernel/unprivileged_userns_clone)"
	if [ "$v" = "1" ]; then
		printf '%s kernel.unprivileged_userns_clone = 1\n' "$OK"
	else
		printf '%s kernel.unprivileged_userns_clone = %s — должно быть 1.\n     Исправление: echo "kernel.unprivileged_userns_clone=1" | sudo tee /etc/sysctl.d/99-userns.conf && sudo sysctl --system\n' "$FAIL" "$v"
	fi
fi

# 3) Ubuntu 23.10+/24.04/26.04: ограничение AppArmor на непривилегированные userns
if [ -r /proc/sys/kernel/apparmor_restrict_unprivileged_userns ]; then
	v="$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns)"
	if [ "$v" = "0" ]; then
		printf '%s kernel.apparmor_restrict_unprivileged_userns = 0 (не ограничивает)\n' "$OK"
	else
		printf '%s kernel.apparmor_restrict_unprivileged_userns = %s — AppArmor ограничивает\n     непривилегированные user namespaces (именно это даёт ошибку\n     "fork/exec /proc/self/exe: operation not permitted").\n     Вариант 1 (точечный): sudo ./apparmor/install.sh (профиль rootless-dind).\n     Вариант 2 (общесистемный): echo "kernel.apparmor_restrict_unprivileged_userns=0" | sudo tee /etc/sysctl.d/99-userns.conf && sudo sysctl --system\n' "$FAIL" "$v"
	fi
fi

# 3b) Ubuntu 26.04: дополнительный sysctl hardening
if [ -r /proc/sys/kernel/apparmor_restrict_unprivileged_unconfined ]; then
	v="$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_unconfined)"
	if [ "$v" = "0" ]; then
		printf '%s kernel.apparmor_restrict_unprivileged_unconfined = 0\n' "$OK"
	else
		printf ' [INFO] kernel.apparmor_restrict_unprivileged_unconfined = %s (Ubuntu 26.04;\n        не важен, если apparmor_restrict_unprivileged_userns=0 — механизм отключается целиком)\n' "$v"
	fi
fi

# 4) AppArmor-отказы по userns в dmesg (если доступно)
if dmesg 2>/dev/null | grep -qiE 'apparmor="DENIED".*(userns|namespace)'; then
	printf '%s в dmesg найдены AppArmor-отказы, связанные с user namespaces\n' "$WARN"
fi

# 5) Docker daemon
if command -v docker >/dev/null 2>&1; then
	if docker info >/dev/null 2>&1; then
		printf '%s docker daemon доступен\n' "$OK"
	else
		printf '%s docker CLI есть, но daemon недоступен или нет прав на доступ\n' "$WARN"
	fi
else
	printf '%s docker не найден\n' "$FAIL"
fi

echo "== Готово =="
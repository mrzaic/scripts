#!/usr/bin/env bash
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Запусти скрипт от root." >&2; exit 1; }
[[ -r /etc/os-release ]] || { echo "Не удалось определить ОС." >&2; exit 1; }
. /etc/os-release
[[ ${ID:-} == debian || ${ID:-} == ubuntu ]] || {
    echo "Поддерживаются только Debian и Ubuntu." >&2
    exit 1
}
[[ -r /dev/tty ]] || { echo "Нужен интерактивный терминал." >&2; exit 1; }

read -r -p "Введите домен или субдомен: " name </dev/tty
name="${name,,}"
name="${name%.}"
if (( ${#name} > 64 )) ||
   [[ ! $name =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]] ||
   [[ $name =~ ^[0-9]+(\.[0-9]+){3}$ ]]; then
    echo "Некорректный домен. Пример: vpn.example.com" >&2
    exit 1
fi

printf 'Установить hostname: %s? [Y/n] ' "$name" >/dev/tty
read -r answer </dev/tty
case "${answer,,}" in
    ''|y|yes|д|да) ;;
    *) echo "Отменено."; exit 0 ;;
esac

echo
echo "Текущая конфигурация:"
hostnamectl status 2>/dev/null || echo "hostname: $(hostname)"
echo "--- /etc/hostname ---"
cat /etc/hostname
echo "--- /etc/hosts ---"
grep -E '^[[:space:]]*127\.0\.1\.1([[:space:]]|$)' /etc/hosts || true

short="${name%%.*}"
tmp="$(mktemp /etc/hosts.XXXXXX)"
trap 'rm -f -- "$tmp"' EXIT
awk -v host="$name" -v short="$short" '
    $1 == "127.0.1.1" { $2 = host; $3 = short; print; found = 1; next }
    { print }
    END { if (!found) print "127.0.1.1", host, short }
' /etc/hosts > "$tmp"
chown --reference=/etc/hosts "$tmp"
chmod --reference=/etc/hosts "$tmp"
mv "$tmp" /etc/hosts

printf '%s\n' "$name" > /etc/hostname
if command -v hostnamectl >/dev/null 2>&1; then
    hostnamectl --static hostname "$name" >/dev/null 2>&1 ||
        hostnamectl --static set-hostname "$name" >/dev/null 2>&1 || true
fi
hostname "$name"
echo "Готово: hostname изменён на $name"

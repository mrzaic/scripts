#!/usr/bin/env bash
set -Eeuo pipefail

# LucX-UI Hostname Changer
# Debian / Ubuntu
#
# Rebuilds the IPv4 part of /etc/hosts:
# - keeps 127.0.0.1 localhost
# - removes old provider/public IPv4 hostname mappings
# - keeps existing comments and IPv6 entries
# - adds 127.0.1.1 <FQDN> <shortname>

die() {
    echo "ОШИБКА: $*" >&2
    exit 1
}

[[ ${EUID} -eq 0 ]] || die "Запусти скрипт от root."
[[ -r /etc/os-release ]] || die "Не удалось определить ОС."
[[ -r /etc/hostname && -w /etc/hostname ]] || die "Нет доступа к /etc/hostname."
[[ -r /etc/hosts && -w /etc/hosts ]] || die "Нет доступа к /etc/hosts."
[[ -r /dev/tty ]] || die "Нужен интерактивный терминал."

. /etc/os-release
case "${ID:-}" in
    debian|ubuntu) ;;
    *) die "Поддерживаются только Debian и Ubuntu." ;;
esac

for cmd in hostnamectl hostname awk getent mktemp; do
    command -v "$cmd" >/dev/null 2>&1 || die "Не найдена необходимая команда: $cmd"
done

echo "======================================"
echo "       LucX-UI Hostname Changer"
echo "======================================"
echo "ОС: ${PRETTY_NAME:-unknown}"
echo

read -r -p "Введите домен или субдомен: " name </dev/tty
name="${name,,}"
name="${name%.}"

if (( ${#name} > 253 )) ||
   [[ ! $name =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]] ||
   [[ $name =~ ^[0-9]+(\.[0-9]+){3}$ ]]; then
    die "Некорректный домен. Пример: vpn.example.com"
fi

IFS='.' read -r -a labels <<< "$name"
for label in "${labels[@]}"; do
    (( ${#label} <= 63 )) || die "Часть домена длиннее 63 символов."
done

short="${name%%.*}"
old_static="$(hostnamectl --static 2>/dev/null || true)"
old_runtime="$(hostname 2>/dev/null || true)"

echo
echo "Текущий static hostname: ${old_static:-не задан}"
echo "Текущий runtime hostname: ${old_runtime:-не задан}"
echo "Новый hostname:          $name"
echo
echo "Будет очищена IPv4-часть /etc/hosts:"
echo "  - останется 127.0.0.1 localhost"
echo "  - будут удалены старые IPv4-записи провайдера и другие IPv4 hostname-записи"
echo "  - будет добавлена 127.0.1.1 $name $short"
echo "Существующие комментарии и IPv6-записи сохранятся."
echo

printf 'Продолжить? [Y/n] ' >/dev/tty
read -r answer </dev/tty
case "${answer,,}" in
    ''|y|yes|д|да) ;;
    *) echo "Отменено."; exit 0 ;;
esac

backup_dir="/root/hostname-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -m 700 "$backup_dir"
cp -a /etc/hostname "$backup_dir/hostname"
cp -a /etc/hosts "$backup_dir/hosts"

hosts_tmp="$(mktemp /etc/hosts.XXXXXX)"
hostname_tmp="$(mktemp /etc/hostname.XXXXXX)"
cleanup() {
    rm -f -- "$hosts_tmp" "$hostname_tmp"
}
trap cleanup EXIT

# Сохраняем комментарии, пустые строки и IPv6-записи.
# Все IPv4 mapping строки удаляем, кроме localhost.
# Это намеренно удаляет в том числе старую публичную запись хостера.
awk '
    /^[[:space:]]*#/ { print; next }
    /^[[:space:]]*$/ { print; next }

    {
        ip = $1

        # IPv6: сохранить строку как есть.
        if (ip ~ /:/) {
            print
            next
        }

        # IPv4 localhost: оставить только имя localhost.
        if (ip == "127.0.0.1") {
            print "127.0.0.1 localhost"
            next
        }

        # Любые другие IPv4 mapping строки намеренно удаляются.
        next
    }
' /etc/hosts > "$hosts_tmp"

# Добавляем единственную актуальную локальную запись hostname.
printf '127.0.1.1 %s %s\n' "$name" "$short" >> "$hosts_tmp"
printf '%s\n' "$name" > "$hostname_tmp"

chown --reference=/etc/hosts "$hosts_tmp"
chmod --reference=/etc/hosts "$hosts_tmp"
chown --reference=/etc/hostname "$hostname_tmp"
chmod --reference=/etc/hostname "$hostname_tmp"

# Устанавливаем файлы и применяем hostname.
mv "$hosts_tmp" /etc/hosts
mv "$hostname_tmp" /etc/hostname

if ! hostnamectl set-hostname "$name"; then
    echo "Не удалось применить hostname. Восстанавливаю исходные файлы." >&2
    cp -a "$backup_dir/hostname" /etc/hostname
    cp -a "$backup_dir/hosts" /etc/hosts
    hostnamectl set-hostname "$old_static" >/dev/null 2>&1 || true
    die "Изменения отменены. Резервная копия: $backup_dir"
fi

hostname "$name"

echo
echo "======================================"
echo "Hostname успешно изменён!"
echo "======================================"
echo
echo "=== ТЕКУЩИЙ HOSTNAME ==="
hostnamectl --static
hostname
echo
echo "=== /etc/hostname ==="
cat /etc/hostname
echo
echo "=== /etc/hosts ==="
cat /etc/hosts
echo
echo "=== ПРОВЕРКА ==="
getent hosts "$name" || true
echo
echo "Резервные копии: $backup_dir"
echo "Старые IPv4-записи, включая записи хостера, удалены из /etc/hosts."
echo "Перезагрузка не требуется; для обновления приглашения SSH переподключись."
echo
echo "ВАЖНО: публичную DNS-запись скрипт не меняет."
echo "Убедись, что A-запись $name указывает на публичный IP этого VPS."

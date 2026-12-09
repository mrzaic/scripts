#!/usr/bin/env bash
set -Eeuo pipefail

# LucX-UI Hostname Changer
# Supported: Debian and Ubuntu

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

command -v hostnamectl >/dev/null 2>&1 || die "Не найдена команда hostnamectl."
command -v awk >/dev/null 2>&1 || die "Не найдена команда awk."
command -v getent >/dev/null 2>&1 || die "Не найдена команда getent."

echo "======================================"
echo "       LucX-UI Hostname Changer"
echo "======================================"
echo "ОС: ${PRETTY_NAME:-unknown}"
echo

read -r -p "Введите домен или субдомен: " name </dev/tty
name="${name,,}"
name="${name%.}"

# Проверяем FQDN: минимум две DNS-метки, без IP-адресов.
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
old_file="$(cat /etc/hostname 2>/dev/null || true)"

echo
echo "Текущий static hostname: ${old_static:-не задан}"
echo "Текущий runtime hostname: ${old_runtime:-не задан}"
echo "Имя в /etc/hostname:     ${old_file:-не задан}"
echo "Новый hostname:          $name"
echo
echo "Будут удалены старые строки /etc/hosts, содержащие прежнее"
echo "полное или короткое имя хоста. Запись 127.0.1.1 будет заменена."
echo "localhost и стандартные IPv6-записи будут сохранены."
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

# Удаляем строки старого hostname (включая запись провайдера с публичным IP),
# удаляем прежние 127.0.1.1 строки и добавляем единственную актуальную запись.
# Остальные строки, localhost и IPv6-конфигурация сохраняются.
awk \
    -v oldfqdn="$old_static" \
    -v oldfile="$old_file" \
    -v oldruntime="$old_runtime" \
    -v oldshort="${old_static%%.*}" '
    function is_old_alias(value) {
        return (value != "" &&
                (tolower(value) == tolower(oldfqdn) ||
                 tolower(value) == tolower(oldfile) ||
                 tolower(value) == tolower(oldruntime) ||
                 tolower(value) == tolower(oldshort)))
    }

    /^[[:space:]]*#/ { print; next }
    NF == 0 { print; next }

    {
        # Всегда пересоздаём локальную 127.0.1.1 запись.
        if ($1 == "127.0.1.1") next

        # Удаляем старые hostname-записи, в том числе строки с IP хостера.
        for (i = 2; i <= NF; i++) {
            if (is_old_alias($i)) next
        }

        print
    }

    END {
        print "127.0.1.1 NEW_HOST NEW_SHORT"
    }
' /etc/hosts | sed \
    -e "s/127\\.0\\.1\\.1 NEW_HOST NEW_SHORT/127.0.1.1 $name $short/" \
    > "$hosts_tmp"

printf '%s\n' "$name" > "$hostname_tmp"

chown --reference=/etc/hosts "$hosts_tmp"
chmod --reference=/etc/hosts "$hosts_tmp"
chown --reference=/etc/hostname "$hostname_tmp"
chmod --reference=/etc/hostname "$hostname_tmp"

# Сначала устанавливаем подготовленные файлы, затем применяем hostname.
mv "$hosts_tmp" /etc/hosts
mv "$hostname_tmp" /etc/hostname

if ! hostnamectl set-hostname "$name"; then
    echo "Не удалось применить hostname через hostnamectl. Восстанавливаю файлы." >&2
    cp -a "$backup_dir/hostname" /etc/hostname
    cp -a "$backup_dir/hosts" /etc/hosts
    hostnamectl set-hostname "$old_static" >/dev/null 2>&1 || true
    die "Изменения отменены. Резервная копия: $backup_dir"
fi

# Явно обновляем runtime hostname для текущей системы.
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
echo "=== ПРОВЕРКА ЛОКАЛЬНОГО РАЗРЕШЕНИЯ ==="
getent hosts "$name" || true
echo
echo "Резервные копии: $backup_dir"
echo "Старые hostname-записи из /etc/hosts удалены."
echo "Перезагрузка не требуется; для обновления приглашения SSH переподключись."
echo
echo "ВАЖНО: публичную DNS-запись скрипт не меняет."
echo "Убедись, что A-запись $name указывает на публичный IP этого VPS."

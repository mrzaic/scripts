#!/usr/bin/env bash
# LucX Node Optimizer 0.1.0
# Conservative Debian/Ubuntu host preparation for LucX-UI/Xray workloads.
set -Eeuo pipefail
IFS=$'\n\t'

VERSION="0.1.0"
SYSCTL_DROPIN="/etc/sysctl.d/90-lucx-node-optimizer.conf"
JOURNAL_DROPIN="/etc/systemd/journald.conf.d/90-lucx-node-optimizer.conf"
BACKUP_ROOT="/var/backups/lucx-node-optimizer"
MANAGED_MARKER="# Managed by LucX Node Optimizer ${VERSION}. Do not edit by hand."

OS_ID=""
OS_PRETTY=""
KERNEL=""
CPU_MODEL=""
CPU_CORES=""
MEM_TOTAL=""
ACTIVE_SERVICES=""
CUSTOM_ACTIVE_SERVICES=""
VPN_INTERFACES=""
XUI_ACTIVE=0
XRAY_ACTIVE=0
PROFILE=""
PROFILE_NOTE=""
CURRENT_CC=""
CURRENT_QDISC=""
AVAILABLE_CC=""
FQ_SUPPORTED=0
IS_CONTAINER=0
SYSCTL_ACTION=""
SYSCTL_REASON=""
JOURNAL_ACTION=""
JOURNAL_REASON=""
BACKUP_DIR=""

read_os_field() {
    local requested="$1" value
    value="$(awk -F= -v key="$requested" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' /etc/os-release 2>/dev/null || true)"
    value="${value#\"}"
    value="${value%\"}"
    value="${value#\'}"
    value="${value%\'}"
    printf '%s' "$value"
}

is_supported_os() {
    [[ "$1" == "debian" || "$1" == "ubuntu" ]]
}

count_queue_dirs() {
    local queue_dir="$1" prefix="$2" item count=0
    for item in "$queue_dir"/"$prefix"-*; do
        [[ -d "$item" ]] || continue
        count=$((count + 1))
    done
    printf '%s' "$count"
}

classify_profile() {
    local xui="$1" xray="$2" vpn_link="$3" custom_units="$4"
    if [[ "$xui" == "1" || "$xray" == "1" || "$vpn_link" == "1" ]]; then
        if [[ "$custom_units" -gt 0 ]]; then
            printf 'active-with-unknown-services'
        else
            printf 'active-vpn'
        fi
    elif [[ "$custom_units" -gt 0 ]]; then
        printf 'uncertain'
    else
        printf 'clean'
    fi
}

sysctl_file_has_target() {
    local target="$1" file="$2" line key
    [[ -r "$file" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        line="${line%%;*}"
        line="${line//[[:space:]]/}"
        [[ -n "$line" ]] || continue
        key="${line%%=*}"
        key="${key#-}"
        key="${key//\//.}"
        # sysctl.d permits wildcard keys; use them as shell patterns intentionally.
        # shellcheck disable=SC2254
        case "$target" in
            $key) return 0 ;;
        esac
    done < "$file"
    return 1
}

sysctl_config_has_target() {
    local target="$1" directory file
    local directories=(/etc/sysctl.d /run/sysctl.d /usr/local/lib/sysctl.d /usr/lib/sysctl.d)
    for directory in "${directories[@]}"; do
        [[ -d "$directory" ]] || continue
        for file in "$directory"/*.conf; do
            [[ -f "$file" ]] || continue
            if [[ "$file" == "$SYSCTL_DROPIN" ]] && is_managed_sysctl_file "$file"; then
                continue
            fi
            if sysctl_file_has_target "$target" "$file"; then
                return 0
            fi
        done
    done
    if [[ -f /etc/sysctl.conf ]] && sysctl_file_has_target "$target" /etc/sysctl.conf; then
        return 0
    fi
    return 1
}

is_managed_sysctl_file() {
    local file="$1" active_count
    [[ -f "$file" && ! -L "$file" ]] || return 1
    grep -qxF "$MANAGED_MARKER" "$file" || return 1
    active_count="$(awk '!/^[[:space:]]*#/ && /[^[:space:]]/ { count++ } END { print count+0 }' "$file")"
    [[ "$active_count" == "2" ]] || return 1
    grep -qxF 'net.core.default_qdisc = fq' "$file" &&
        grep -qxF 'net.ipv4.tcp_congestion_control = bbr' "$file"
}

journal_value_from_stream() {
    awk '
        /^[[:space:]]*\[Journal\][[:space:]]*$/ { in_journal=1; next }
        /^[[:space:]]*\[/ { in_journal=0 }
        in_journal {
            line=$0
            sub(/[[:space:]]*[#;].*$/, "", line)
            if (line ~ /^[[:space:]]*SystemMaxUse[[:space:]]*=/) {
                sub(/^[[:space:]]*SystemMaxUse[[:space:]]*=[[:space:]]*/, "", line)
                sub(/[[:space:]]*$/, "", line)
                value=line
                found=1
            }
        }
        END { if (found) print value; else print "__UNSET__" }
    '
}

is_managed_journal_file() {
    local file="$1" active_count
    [[ -f "$file" && ! -L "$file" ]] || return 1
    grep -qxF "$MANAGED_MARKER" "$file" || return 1
    active_count="$(awk '!/^[[:space:]]*#/ && /[^[:space:]]/ { count++ } END { print count+0 }' "$file")"
    [[ "$active_count" == "2" ]] || return 1
    grep -qxF '[Journal]' "$file" && grep -qxF 'SystemMaxUse=200M' "$file"
}

decide_bbr_action() {
    local current_cc="$1" current_qdisc="$2" bbr_available="$3"
    local fq_supported="$4" conflict="$5" container="$6" uncertain="$7"
    if [[ "$container" == "1" ]]; then
        printf 'skip: контейнерная среда; sysctl может затронуть общий kernel'
    elif [[ "$uncertain" == "1" ]]; then
        printf 'skip: обнаружены неидентифицированные активные службы'
    elif [[ "$conflict" == "1" ]]; then
        printf 'skip: параметры уже заданы сторонней sysctl-политикой'
    elif [[ "$current_cc" == "bbr" && "$current_qdisc" == "fq" ]]; then
        printf 'already'
    elif [[ "$bbr_available" != "1" ]]; then
        printf 'skip: текущий kernel не объявляет BBR доступным'
    elif [[ "$fq_supported" != "1" ]]; then
        printf 'skip: поддержку qdisc fq не удалось подтвердить'
    elif [[ "$current_cc" != "cubic" || ( "$current_qdisc" != "fq_codel" && "$current_qdisc" != "pfifo_fast" ) ]]; then
        printf 'skip: текущие алгоритмы отличаются от стандартного профиля; возможна внешняя настройка'
    else
        printf 'apply'
    fi
}

detect_container() {
    local result=""
    if ! command -v systemd-detect-virt >/dev/null 2>&1; then
        IS_CONTAINER=1
        return
    fi
    result="$(systemd-detect-virt --container 2>/dev/null || true)"
    [[ -n "$result" && "$result" != "none" ]] && IS_CONTAINER=1
    return 0
}

detect_services() {
    local unit fragment iface details
    ACTIVE_SERVICES="$(systemctl list-units --type=service --state=running --no-legend --no-pager 2>/dev/null | awk '{print $1}' || true)"
    XUI_ACTIVE=0
    XRAY_ACTIVE=0
    CUSTOM_ACTIVE_SERVICES=""
    VPN_INTERFACES=""

    if printf '%s\n' "$ACTIVE_SERVICES" | awk '$1 == "x-ui.service" { found=1 } END { exit !found }'; then
        XUI_ACTIVE=1
    fi
    if command -v pgrep >/dev/null 2>&1; then
        pgrep -x xray >/dev/null 2>&1 && XRAY_ACTIVE=1
    elif ps -eo comm= 2>/dev/null | awk '$1 == "xray" { found=1 } END { exit !found }'; then
        XRAY_ACTIVE=1
    fi

    if command -v ip >/dev/null 2>&1; then
        for iface in /sys/class/net/*; do
            [[ -e "$iface" ]] || continue
            iface="${iface##*/}"
            [[ "$iface" == "lo" ]] && continue
            details="$(ip -details -o link show dev "$iface" 2>/dev/null || true)"
            if printf '%s' "$details" | grep -Eqi 'wireguard|amneziawg'; then
                VPN_INTERFACES+="${iface} "
            fi
        done
    fi

    while IFS= read -r unit; do
        [[ -n "$unit" && "$unit" != "x-ui.service" ]] || continue
        fragment="$(systemctl show -p FragmentPath --value "$unit" 2>/dev/null || true)"
        case "$fragment" in
            /etc/systemd/system/*|/usr/local/lib/systemd/system/*|/run/systemd/system/*)
                CUSTOM_ACTIVE_SERVICES+="${unit}"$'\n'
                ;;
        esac
    done <<< "$ACTIVE_SERVICES"
}

detect_profile() {
    local vpn_link=0 custom_count
    [[ -n "$VPN_INTERFACES" ]] && vpn_link=1
    custom_count="$(printf '%s\n' "$CUSTOM_ACTIVE_SERVICES" | awk 'NF { n++ } END { print n+0 }')"
    PROFILE="$(classify_profile "$XUI_ACTIVE" "$XRAY_ACTIVE" "$vpn_link" "$custom_count")"
    case "$PROFILE" in
        active-vpn)
            PROFILE_NOTE="обнаружена активная панель x-ui, процесс Xray или интерфейс WireGuard/AmneziaWG"
            ;;
        active-with-unknown-services)
            PROFILE_NOTE="VPN/панель обнаружены, также работают пользовательские службы с неясным назначением"
            ;;
        uncertain)
            PROFILE_NOTE="известные маркеры LucX/Xray/VPN не найдены, но обнаружены пользовательские службы"
            ;;
        clean)
            PROFILE_NOTE="маркеры LucX/Xray/VPN и пользовательские службы не обнаружены"
            ;;
    esac
}

fq_is_supported() {
    local config="/boot/config-${KERNEL}"
    if [[ -r "$config" ]] && grep -Eq '^CONFIG_NET_SCH_FQ=(y|m)$' "$config"; then
        return 0
    fi
    if [[ -r /proc/config.gz ]] && command -v zgrep >/dev/null 2>&1 && zgrep -Eq '^CONFIG_NET_SCH_FQ=(y|m)$' /proc/config.gz; then
        return 0
    fi
    if command -v modinfo >/dev/null 2>&1 && modinfo -k "$KERNEL" sch_fq >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

precheck_sysctl() {
    local conflict=0 uncertain=0 decision bbr_available=0
    CURRENT_CC="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)"
    CURRENT_QDISC="$(sysctl -n net.core.default_qdisc 2>/dev/null || true)"
    AVAILABLE_CC="$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)"
    if [[ " $AVAILABLE_CC " == *" bbr "* ]]; then
        bbr_available=1
    fi
    FQ_SUPPORTED=0
    fq_is_supported && FQ_SUPPORTED=1
    [[ "$PROFILE" == "uncertain" || "$PROFILE" == "active-with-unknown-services" ]] && uncertain=1
    if sysctl_config_has_target net.ipv4.tcp_congestion_control || sysctl_config_has_target net.core.default_qdisc; then
        conflict=1
    fi
    if [[ -e "$SYSCTL_DROPIN" || -L "$SYSCTL_DROPIN" ]] && ! is_managed_sysctl_file "$SYSCTL_DROPIN"; then
        conflict=1
    fi
    decision="$(decide_bbr_action "$CURRENT_CC" "$CURRENT_QDISC" "$bbr_available" "$FQ_SUPPORTED" "$conflict" "$IS_CONTAINER" "$uncertain")"
    case "$decision" in
        apply)
            SYSCTL_ACTION="apply"
            SYSCTL_REASON="BBR и fq поддерживаются; найден только стандартный профиль cubic/fq_codel или pfifo_fast"
            ;;
        already)
            SYSCTL_ACTION="already"
            SYSCTL_REASON="уже активны BBR и fq"
            ;;
        *)
            SYSCTL_ACTION="skip"
            SYSCTL_REASON="${decision#skip: }"
            ;;
    esac
}

precheck_journal() {
    local current_value config
    JOURNAL_ACTION="skip"
    if ! command -v systemd-analyze >/dev/null 2>&1; then
        JOURNAL_REASON="systemd-analyze отсутствует, эффективную конфигурацию нельзя надёжно проверить"
        return
    fi
    if ! config="$(systemd-analyze cat-config systemd/journald.conf 2>/dev/null)"; then
        JOURNAL_REASON="systemd-analyze не смог прочитать конфигурацию journald"
        return
    fi
    current_value="$(printf '%s\n' "$config" | journal_value_from_stream)"
    if [[ -L "$JOURNAL_DROPIN" || ( -e "$JOURNAL_DROPIN" && ! -f "$JOURNAL_DROPIN" ) ]]; then
        JOURNAL_REASON="путь управляемого drop-in занят ссылкой или объектом другого типа"
    elif [[ -e "$JOURNAL_DROPIN" ]] && ! is_managed_journal_file "$JOURNAL_DROPIN"; then
        JOURNAL_REASON="файл drop-in уже существует и не принадлежит оптимизатору"
    elif [[ "$current_value" == "200M" ]]; then
        JOURNAL_ACTION="already"
        JOURNAL_REASON="эффективный SystemMaxUse уже равен 200M"
    elif [[ "$current_value" != "__UNSET__" ]]; then
        JOURNAL_REASON="SystemMaxUse уже задан как '${current_value}', существующую политику не переопределяем"
    else
        JOURNAL_ACTION="apply"
        JOURNAL_REASON="активное значение SystemMaxUse не задано"
    fi
}

inventory_nics() {
    local iface rx tx speed driver
    local found=0
    for iface in /sys/class/net/*; do
        [[ -e "$iface" ]] || continue
        iface="${iface##*/}"
        [[ "$iface" == "lo" ]] && continue
        found=1
        rx="$(count_queue_dirs "/sys/class/net/${iface}/queues" rx)"
        tx="$(count_queue_dirs "/sys/class/net/${iface}/queues" tx)"
        speed="$(cat "/sys/class/net/${iface}/speed" 2>/dev/null || true)"
        driver="unknown/virtual"
        if [[ -e "/sys/class/net/${iface}/device/driver" ]]; then
            driver="$(basename "$(readlink -f "/sys/class/net/${iface}/device/driver" 2>/dev/null || true)")"
            [[ -n "$driver" ]] || driver="unknown"
        fi
        [[ "$speed" =~ ^[0-9]+$ ]] || speed="unknown"
        printf '  - %s: driver=%s, RX queues=%s, TX queues=%s, speed=%s Mbps\n' "$iface" "$driver" "$rx" "$tx" "$speed"
    done
    if [[ "$found" == "0" ]]; then
        printf '  - интерфейсы кроме loopback не обнаружены\n'
    fi
}

inventory_services() {
    local count shown=0 unit
    count="$(printf '%s\n' "$ACTIVE_SERVICES" | awk 'NF { n++ } END { print n+0 }')"
    printf '  - всего активных systemd-служб: %s\n' "$count"
    while IFS= read -r unit; do
        [[ -n "$unit" ]] || continue
        printf '  - %s\n' "$unit"
        shown=$((shown + 1))
        [[ "$shown" -ge 20 ]] && break
    done <<< "$ACTIVE_SERVICES"
    if [[ "$count" -gt 20 ]]; then
        printf '  - ещё %s; полный список будет сохранён в резервном отчёте\n' "$((count - 20))"
    fi
    printf '  - x-ui.service active: %s; процесс Xray: %s\n' "$([[ "$XUI_ACTIVE" == 1 ]] && printf yes || printf no)" "$([[ "$XRAY_ACTIVE" == 1 ]] && printf yes || printf no)"
    if [[ -n "$VPN_INTERFACES" ]]; then
        printf '  - VPN-интерфейсы по фактическому типу: %s\n' "${VPN_INTERFACES% }"
    fi
    if [[ -n "$CUSTOM_ACTIVE_SERVICES" ]]; then
        printf '  - неидентифицированные пользовательские службы: %s\n' "$(printf '%s' "$CUSTOM_ACTIVE_SERVICES" | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
    fi
}

inventory_sysctls() {
    local key value
    local keys=(
        net.ipv4.tcp_congestion_control
        net.core.default_qdisc
        net.core.rmem_max
        net.core.wmem_max
        net.core.netdev_max_backlog
        net.ipv4.tcp_rmem
        net.ipv4.tcp_wmem
        fs.file-max
        net.ipv4.ip_forward
        net.ipv6.conf.all.forwarding
    )
    for key in "${keys[@]}"; do
        value="$(sysctl -n "$key" 2>/dev/null || true)"
        [[ -n "$value" ]] || value="unavailable"
        printf '  - %s = %s\n' "$key" "$value"
    done
}

print_snapshot() {
    printf '\nLucX Node Optimizer %s\n' "$VERSION"
    printf 'ОС: %s (ID=%s)\n' "$OS_PRETTY" "$OS_ID"
    printf 'Ядро: %s\nCPU: %s; логических CPU: %s\nRAM: %s\n' "$KERNEL" "$CPU_MODEL" "$CPU_CORES" "$MEM_TOTAL"
    printf 'Профиль: %s (%s)\n' "$PROFILE" "$PROFILE_NOTE"
    printf '\nСетевые интерфейсы и очереди:\n'
    inventory_nics
    printf '\nАктивные службы и обнаруженные процессы:\n'
    inventory_services
    printf '\nТекущие ключевые sysctl:\n'
    inventory_sysctls
}

print_plan() {
    printf '\nДля этого сервера планируется:\n'
    printf '  1. apt update, apt upgrade -y и apt autoclean — обновить установленные пакеты; сами пакеты этим скриптом откатить нельзя. APT может перезапустить службы.\n'
    if [[ "$JOURNAL_ACTION" == "apply" ]]; then
        printf '  2. journald: установить SystemMaxUse=200M через отдельный drop-in; %s.\n' "$JOURNAL_REASON"
    elif [[ "$JOURNAL_ACTION" == "already" ]]; then
        printf '  2. journald: оставить без изменений — %s.\n' "$JOURNAL_REASON"
    else
        printf '  2. journald: пропустить — %s.\n' "$JOURNAL_REASON"
    fi
    if [[ "$SYSCTL_ACTION" == "apply" ]]; then
        printf '  3. TCP: включить BBR + fq — алгоритм очереди может эффективнее распределять TCP-трафик; %s.\n' "$SYSCTL_REASON"
    elif [[ "$SYSCTL_ACTION" == "already" ]]; then
        printf '  3. TCP: оставить BBR + fq — %s.\n' "$SYSCTL_REASON"
    else
        printf '  3. TCP: пропустить BBR + fq — %s.\n' "$SYSCTL_REASON"
    fi
    printf '  4. NIC/очереди: только учесть найденные интерфейсы и число очередей; параметры NIC не менять.\n'
    printf '  5. SSH, firewall, маршрутизацию, DNS, inbound, пользователей, подписки/Gist и конфигурацию панели не менять.\n'
    printf '\nПакетный upgrade не имеет отката в этом скрипте. Резервные копии будут созданы только для конфигурационных файлов, которые он изменит.\n'
}

confirm_default_yes() {
    local prompt="$1" answer=""
    read -r -p "$prompt [Y/n] " answer || return 1
    answer="${answer,,}"
    case "$answer" in
        ""|y|yes) return 0 ;;
        n|no) return 1 ;;
        *) printf 'Понимаю только Y/Enter или n. Изменения не подтверждены.\n' >&2; return 1 ;;
    esac
}

make_backup_dir() {
    local timestamp
    timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
    install -d -m 700 "$BACKUP_ROOT"
    BACKUP_DIR="$(mktemp -d "${BACKUP_ROOT}/${timestamp}.XXXXXX")"
    chmod 700 "$BACKUP_DIR"
}

backup_target() {
    local target="$1" destination
    [[ -e "$target" ]] || { printf ''; return 0; }
    destination="${BACKUP_DIR}${target}"
    install -d -m 700 "$(dirname "$destination")"
    cp -a -- "$target" "$destination"
    printf '%s' "$destination"
}

restore_target() {
    local target="$1" backup="$2"
    if [[ -n "$backup" && -e "$backup" ]]; then
        install -d -m 755 "$(dirname "$target")"
        cp -a -- "$backup" "$target"
    else
        rm -f -- "$target"
    fi
}

write_sysctl_dropin() {
    local temporary
    install -d -m 755 "$(dirname "$SYSCTL_DROPIN")"
    temporary="$(mktemp "${SYSCTL_DROPIN}.tmp.XXXXXX")"
    {
        printf '%s\n' "$MANAGED_MARKER"
        printf '%s\n' 'net.core.default_qdisc = fq' 'net.ipv4.tcp_congestion_control = bbr'
    } > "$temporary"
    chmod 644 "$temporary"
    chown root:root "$temporary"
    mv -f -- "$temporary" "$SYSCTL_DROPIN"
}

write_journal_dropin() {
    local temporary
    install -d -m 755 "$(dirname "$JOURNAL_DROPIN")"
    temporary="$(mktemp "${JOURNAL_DROPIN}.tmp.XXXXXX")"
    {
        printf '%s\n' "$MANAGED_MARKER"
        printf '%s\n' '[Journal]' 'SystemMaxUse=200M'
    } > "$temporary"
    chmod 644 "$temporary"
    chown root:root "$temporary"
    mv -f -- "$temporary" "$JOURNAL_DROPIN"
}

verify_journal() {
    local config value
    systemctl is-active --quiet systemd-journald.service || return 1
    config="$(systemd-analyze cat-config systemd/journald.conf 2>/dev/null)" || return 1
    value="$(printf '%s\n' "$config" | journal_value_from_stream)"
    [[ "$value" == "200M" ]]
}

apply_sysctl() {
    local old_cc="$CURRENT_CC" old_qdisc="$CURRENT_QDISC" backup=""
    backup="$(backup_target "$SYSCTL_DROPIN")"
    if ! write_sysctl_dropin; then
        printf 'Не удалось записать sysctl drop-in.\n' >&2
        restore_target "$SYSCTL_DROPIN" "$backup"
        return 1
    fi
    if ! sysctl -w net.core.default_qdisc=fq >/dev/null || ! sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null; then
        printf 'Не удалось применить BBR/fq; восстанавливаю прежние значения и файл.\n' >&2
        [[ -n "$old_qdisc" ]] && sysctl -w "net.core.default_qdisc=${old_qdisc}" >/dev/null 2>&1 || true
        [[ -n "$old_cc" ]] && sysctl -w "net.ipv4.tcp_congestion_control=${old_cc}" >/dev/null 2>&1 || true
        restore_target "$SYSCTL_DROPIN" "$backup"
        return 1
    fi
    if [[ "$(sysctl -n net.core.default_qdisc 2>/dev/null || true)" != "fq" ||
          "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)" != "bbr" ]]; then
        printf 'Проверка BBR/fq не прошла; восстанавливаю прежние значения и файл.\n' >&2
        [[ -n "$old_qdisc" ]] && sysctl -w "net.core.default_qdisc=${old_qdisc}" >/dev/null 2>&1 || true
        [[ -n "$old_cc" ]] && sysctl -w "net.ipv4.tcp_congestion_control=${old_cc}" >/dev/null 2>&1 || true
        restore_target "$SYSCTL_DROPIN" "$backup"
        return 1
    fi
    return 0
}

apply_journal() {
    local backup=""
    backup="$(backup_target "$JOURNAL_DROPIN")"
    if ! write_journal_dropin; then
        printf 'Не удалось записать journald drop-in.\n' >&2
        restore_target "$JOURNAL_DROPIN" "$backup"
        return 1
    fi
    if ! systemctl restart systemd-journald.service || ! verify_journal; then
        printf 'Проверка journald не прошла; восстанавливаю прежний drop-in.\n' >&2
        restore_target "$JOURNAL_DROPIN" "$backup"
        systemctl restart systemd-journald.service >/dev/null 2>&1 || true
        return 1
    fi
    return 0
}

write_inventory_files() {
    {
        print_snapshot
        printf '\nПолный список активных служб:\n%s\n' "${ACTIVE_SERVICES:-none}"
    } > "${BACKUP_DIR}/inventory.txt"
    chmod 600 "${BACKUP_DIR}/inventory.txt"
    if ! sysctl -a > "${BACKUP_DIR}/sysctl-all.txt" 2> "${BACKUP_DIR}/sysctl-all-stderr.txt"; then
        printf 'Предупреждение: полный sysctl-снимок получен не полностью.\n' >&2
    fi
    chmod 600 "${BACKUP_DIR}/sysctl-all.txt" "${BACKUP_DIR}/sysctl-all-stderr.txt" 2>/dev/null || true
}

run_apt_updates() {
    if ! DEBIAN_FRONTEND=noninteractive apt update; then
        printf 'apt update завершился с ошибкой. Остальные изменения пропущены.\n' >&2
        return 1
    fi
    if ! DEBIAN_FRONTEND=noninteractive apt upgrade -y \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold; then
        printf 'apt upgrade завершился с ошибкой. Остальные изменения пропущены.\n' >&2
        return 1
    fi
    if ! DEBIAN_FRONTEND=noninteractive apt autoclean; then
        printf 'apt autoclean завершился с ошибкой. Остальные изменения пропущены.\n' >&2
        return 1
    fi
    return 0
}

write_final_summary() {
    printf '\nПроверка завершена.\n'
    printf 'Резервная папка и инвентаризация: %s\n' "$BACKUP_DIR"
    [[ "$SYSCTL_ACTION" == "apply" ]] && printf 'BBR/fq: применены и проверены.\n'
    [[ "$SYSCTL_ACTION" == "already" ]] && printf 'BBR/fq: уже были активны.\n'
    [[ "$SYSCTL_ACTION" == "skip" ]] && printf 'BBR/fq: пропущены — %s.\n' "$SYSCTL_REASON"
    [[ "$JOURNAL_ACTION" == "apply" ]] && printf 'journald SystemMaxUse=200M: применён и проверен.\n'
    [[ "$JOURNAL_ACTION" == "already" ]] && printf 'journald SystemMaxUse=200M: уже был задан.\n'
    [[ "$JOURNAL_ACTION" == "skip" ]] && printf 'journald: пропущен — %s.\n' "$JOURNAL_REASON"
    return 0
}

main() {
    local failure=0
    if [[ "$#" -gt 0 ]]; then
        printf 'Аргументы не поддерживаются. Запускайте скрипт без параметров.\n' >&2
        return 2
    fi
    if [[ "$(id -u)" != "0" ]]; then
        printf 'Запустите скрипт от root или через sudo.\n' >&2
        return 1
    fi
    if [[ ! -t 0 || ! -t 1 ]]; then
        printf 'Нужен интерактивный терминал: скрипт запрашивает два подтверждения.\n' >&2
        return 1
    fi
    if [[ ! -r /etc/os-release ]]; then
        printf 'Не найден /etc/os-release; тип ОС не определён.\n' >&2
        return 1
    fi
    OS_ID="$(read_os_field ID)"
    OS_PRETTY="$(read_os_field PRETTY_NAME)"
    if ! is_supported_os "$OS_ID"; then
        printf 'Поддерживаются только Debian и Ubuntu; обнаружено: %s.\n' "${OS_PRETTY:-unknown}" >&2
        return 1
    fi
    if [[ ! -d /run/systemd/system ]] || ! command -v systemctl >/dev/null 2>&1; then
        printf 'Не обнаружен работающий systemd; изменения не выполняются.\n' >&2
        return 1
    fi
    if ! command -v apt >/dev/null 2>&1 || ! command -v sysctl >/dev/null 2>&1; then
        printf 'Не найдены apt или sysctl; изменения не выполняются.\n' >&2
        return 1
    fi

    KERNEL="$(uname -r)"
    CPU_MODEL="$(awk -F: '/model name|Hardware|Processor/ { gsub(/^[[:space:]]+/, "", $2); print $2; exit }' /proc/cpuinfo 2>/dev/null || true)"
    [[ -n "$CPU_MODEL" ]] || CPU_MODEL="не определён"
    CPU_CORES="$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf 'unknown')"
    MEM_TOTAL="$(awk '/^MemTotal:/ { printf "%.1f GiB", $2/1024/1024; found=1; exit } END { if (!found) print "unknown" }' /proc/meminfo 2>/dev/null)"
    detect_container
    detect_services
    detect_profile
    precheck_sysctl
    precheck_journal

    print_snapshot
    print_plan
    if ! confirm_default_yes 'Применить перечисленные действия?'; then
        printf 'Отменено; изменения не внесены.\n'
        return 0
    fi

    if ! make_backup_dir; then
        printf 'Не удалось создать защищённую папку резервных копий.\n' >&2
        return 1
    fi
    write_inventory_files
    if ! run_apt_updates; then
        printf '\nИзменения sysctl/journald и перезагрузка пропущены. Резервная инвентаризация: %s\n' "$BACKUP_DIR" >&2
        return 1
    fi

    # Re-check after APT because a package may have added a system policy.
    precheck_sysctl
    precheck_journal
    if [[ "$SYSCTL_ACTION" == "apply" ]] && ! apply_sysctl; then
        failure=1
        SYSCTL_ACTION="skip"
        SYSCTL_REASON="ошибка применения или проверки; прежние значения восстановлены, если это удалось"
    fi
    if [[ "$JOURNAL_ACTION" == "apply" ]] && ! apply_journal; then
        failure=1
        JOURNAL_ACTION="skip"
        JOURNAL_REASON="ошибка применения или проверки; прежний файл восстановлен, если это удалось"
    fi

    if [[ "$failure" == "1" ]]; then
        write_final_summary
        printf 'Есть ошибки. Перезагрузка автоматически не предлагается; проверьте сообщения выше и при необходимости перезагрузите вручную.\n' >&2
        return 1
    fi

    write_final_summary
    printf 'Все запланированные действия проверены. Для полного включения настроек требуется перезагрузка.\n'
    if confirm_default_yes 'Перезагрузить сервер сейчас?'; then
        printf 'Отправляю запрос на перезагрузку.\n'
        systemctl reboot
    else
        printf 'Перезагрузка отложена. Выполните её позже вручную.\n'
    fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi

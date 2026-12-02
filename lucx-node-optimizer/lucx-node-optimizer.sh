#!/usr/bin/env bash
# LucX Node Optimizer 0.1.2
# Conservative Debian/Ubuntu host preparation for LucX-UI/Xray workloads.
set -Eeuo pipefail
IFS=$'\n\t'

VERSION="0.1.2"
SYSCTL_DROPIN="/etc/sysctl.d/90-lucx-node-optimizer.conf"
NETWORK_DROPIN="/etc/sysctl.d/91-lucx-node-optimizer-network.conf"
JOURNAL_DROPIN="/etc/systemd/journald.conf.d/90-lucx-node-optimizer.conf"
XUI_LIMIT_DROPIN="/etc/systemd/system/x-ui.service.d/90-lucx-node-optimizer-limits.conf"
SWAP_FILE="/swapfile"
SWAP_SIZE_KB=2097152
BACKUP_ROOT="/var/backups/lucx-node-optimizer"
MANAGED_MARKER="# Managed by LucX Node Optimizer ${VERSION}. Do not edit by hand."
COLOR_CYAN=""
COLOR_YELLOW=""
COLOR_WHITE=""
COLOR_RESET=""

OS_ID=""
OS_PRETTY=""
KERNEL=""
CPU_MODEL=""
CPU_CORES=""
MEM_TOTAL=""
MEM_TOTAL_KB=0
ACTIVE_SERVICES=""
CUSTOM_ACTIVE_SERVICES=""
VPN_INTERFACES=""
XUI_ACTIVE=0
XRAY_ACTIVE=0
CURRENT_CC=""
CURRENT_QDISC=""
SYSCTL_ACTION=""
SYSCTL_REASON=""
SYSCTL_LINES=()
JOURNAL_ACTION=""
JOURNAL_REASON=""
NETWORK_ACTION=""
NETWORK_REASON=""
NETWORK_LINES=()
NETWORK_KEYS=()
NETWORK_OLD_VALUES=()
NETWORK_TUNABLES=()
SWAP_ACTION=""
SWAP_REASON=""
SWAP_ROOT_FS=""
SWAP_FREE_KB=0
XUI_LIMIT_ACTION=""
XUI_LIMIT_REASON=""
XUI_LIMIT_SOFT=""
CONNTRACK_COUNT=""
CONNTRACK_MAX=""
CONNTRACK_NOTE=""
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
            if { [[ "$file" == "$SYSCTL_DROPIN" ]] || [[ "$file" == "$NETWORK_DROPIN" ]]; } && is_managed_sysctl_file "$file"; then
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

managed_marker_matches() {
    local file="$1"
    [[ -f "$file" && ! -L "$file" ]] || return 1
    grep -Eq '^# Managed by LucX Node Optimizer [0-9]+\.[0-9]+\.[0-9]+\. Do not edit by hand\.$' "$file"
}

is_managed_sysctl_file() {
    local file="$1" active_count line key value current seen=""
    [[ -f "$file" && ! -L "$file" ]] || return 1
    managed_marker_matches "$file" || return 1
    if [[ "$file" == "$SYSCTL_DROPIN" ]]; then
        active_count=0
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%%#*}"
            [[ "$line" == *"="* ]] || continue
            key="${line%%=*}"
            key="${key//[[:space:]]/}"
            key="${key#-}"
            value="${line#*=}"
            value="${value//[[:space:]]/}"
            case "$key:$value" in
                net.core.default_qdisc:fq|net.ipv4.tcp_congestion_control:bbr) ;;
                *) return 1 ;;
            esac
            case " $seen " in
                *" $key "*) return 1 ;;
            esac
            seen+="${key} "
            active_count=$((active_count + 1))
        done < "$file"
        [[ "$active_count" -gt 0 ]]
        return $?
    fi
    [[ "$file" == "$NETWORK_DROPIN" ]] || return 1
    active_count=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        [[ "$line" == *"="* ]] || continue
        key="${line%%=*}"
        key="${key//[[:space:]]/}"
        value="${line#*=}"
        value="${value//[[:space:]]/}"
        case "$key" in
            net.core.rmem_max|net.core.wmem_max|net.core.netdev_max_backlog|net.core.somaxconn|net.ipv4.tcp_rmem|net.ipv4.tcp_wmem|net.ipv4.tcp_max_syn_backlog|net.ipv4.tcp_fastopen|net.ipv4.tcp_keepalive_time|net.ipv4.tcp_keepalive_intvl|net.ipv4.tcp_keepalive_probes|net.ipv4.tcp_fin_timeout|net.ipv4.ip_local_port_range|fs.file-max) ;;
            *) return 1 ;;
        esac
        case " $seen " in
            *" $key "*) return 1 ;;
        esac
        current="$(sysctl -n "$key" 2>/dev/null | tr -d '[:space:]' || true)"
        [[ -n "$current" && "$current" == "$value" ]] || return 1
        seen+="${key} "
        active_count=$((active_count + 1))
    done < "$file"
    [[ "$active_count" -gt 0 ]]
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
    managed_marker_matches "$file" || return 1
    active_count="$(awk '!/^[[:space:]]*#/ && /[^[:space:]]/ { count++ } END { print count+0 }' "$file")"
    [[ "$active_count" == "2" ]] || return 1
    grep -qxF '[Journal]' "$file" && grep -qxF 'SystemMaxUse=200M' "$file"
}

decide_bbr_action() {
    local current_cc="$1" current_qdisc="$2" policy_conflict="${3:-}"
    if [[ "$current_cc" == "bbr" && "$current_qdisc" == "fq" ]]; then
        printf 'already'
    elif [[ -n "$policy_conflict" ]]; then
        printf 'skip: %s' "$policy_conflict"
    else
        printf 'apply'
    fi
}

decide_swap_action() {
    local memory_kb="$1" active_swap="$2" configured_swap="$3" file_exists="$4"
    local filesystem="$5" free_kb="$6"
    if [[ "$memory_kb" -gt "$SWAP_SIZE_KB" ]]; then
        printf 'skip: RAM больше 2 GiB; новый swap-файл не создаётся'
    elif [[ "$active_swap" == "1" ]]; then
        printf 'already'
    elif [[ "$configured_swap" == "1" ]]; then
        printf 'skip: в fstab уже есть неактивная swap-запись; её назначение нужно проверить'
    elif [[ "$file_exists" == "1" ]]; then
        printf 'skip: /swapfile уже существует и не будет перезаписан'
    elif [[ "$filesystem" != "ext4" && "$filesystem" != "xfs" ]]; then
        printf 'skip: корневая файловая система %s не входит в проверенные ext4/xfs' "$filesystem"
    elif [[ "$free_kb" -lt "$((SWAP_SIZE_KB + 262144))" ]]; then
        printf 'skip: свободного места меньше 2 GiB плюс 256 MiB запаса'
    else
        printf 'apply'
    fi
}

network_buffer_target() {
    local memory_kb="$1"
    if [[ "$memory_kb" -le "$SWAP_SIZE_KB" ]]; then
        printf '4194304'
    elif [[ "$memory_kb" -le 4194304 ]]; then
        printf '8388608'
    else
        printf '16777216'
    fi
}

network_backlog_target() {
    local rx_queues="$1" cpu_cores="$2" parallelism
    [[ "$rx_queues" =~ ^[0-9]+$ && "$cpu_cores" =~ ^[0-9]+$ ]] || { printf '0'; return; }
    [[ "$rx_queues" -gt 0 && "$cpu_cores" -gt 0 ]] || { printf '0'; return; }
    parallelism="$rx_queues"
    [[ "$cpu_cores" -lt "$parallelism" ]] && parallelism="$cpu_cores"
    [[ "$parallelism" -gt 4 ]] && parallelism=4
    [[ "$parallelism" -lt 2 ]] && parallelism=2
    printf '%s' "$((parallelism * 1024))"
}

network_listen_queue_target() {
    local memory_kb="$1" cpu_cores="$2" target cpu_cap
    [[ "$memory_kb" =~ ^[0-9]+$ && "$cpu_cores" =~ ^[0-9]+$ ]] || { printf '0'; return; }
    [[ "$memory_kb" -gt 0 && "$cpu_cores" -gt 0 ]] || { printf '0'; return; }
    if [[ "$memory_kb" -le "$SWAP_SIZE_KB" ]]; then
        target=4096
    elif [[ "$memory_kb" -le 8388608 ]]; then
        target=8192
    else
        target=16384
    fi
    cpu_cap="$((cpu_cores * 4096))"
    [[ "$target" -gt "$cpu_cap" ]] && target="$cpu_cap"
    [[ "$target" -lt 2048 ]] && target=2048
    printf '%s' "$target"
}

configure_colors() {
    if [[ -t 1 && -n "${TERM:-}" && "$TERM" != "dumb" && -z "${NO_COLOR:-}" ]]; then
        COLOR_CYAN=$'\033[1;36m'
        COLOR_YELLOW=$'\033[1;33m'
        COLOR_WHITE=$'\033[1;37m'
        COLOR_RESET=$'\033[0m'
    fi
}

add_default_sysctl_candidate() {
    local key="$1" current="$2" desired="$3" known_defaults="$4"
    [[ -n "$current" && "$current" != "$desired" ]] || return 1
    case " $known_defaults " in
        *" $current "*) ;;
        *) return 1 ;;
    esac
    sysctl_config_has_target "$key" && return 1
    add_network_candidate "$key" "$current" "$desired"
}

decide_xui_limit_action() {
    local active="$1" soft_limit="$2" explicit_limit="$3" target_conflict="$4"
    if [[ "$target_conflict" == "1" ]]; then
        printf 'skip: целевой systemd drop-in занят или изменён вручную'
    elif [[ "$soft_limit" =~ ^[0-9]+$ ]] && [[ "$soft_limit" -ge 65535 ]]; then
        printf 'already'
    elif [[ "$explicit_limit" == "1" ]]; then
        printf 'skip: LimitNOFILE уже явно задан в конфигурации службы'
    elif [[ "$soft_limit" == "1024" || ( "$active" != "1" && -z "$soft_limit" ) ]]; then
        printf 'apply'
    elif [[ -z "$soft_limit" ]]; then
        printf 'skip: текущий лимит службы не удалось прочитать'
    else
        printf 'skip: текущий лимит %s отличается от стандартного systemd; возможна внешняя настройка' "$soft_limit"
    fi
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

precheck_sysctl() {
    local decision policy_conflict=""
    CURRENT_CC="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)"
    CURRENT_QDISC="$(sysctl -n net.core.default_qdisc 2>/dev/null || true)"
    if [[ -L "$SYSCTL_DROPIN" || ( -e "$SYSCTL_DROPIN" && ! -f "$SYSCTL_DROPIN" ) ]]; then
        policy_conflict="путь настройки BBR/fq занят ссылкой или объектом другого типа"
    elif [[ -e "$SYSCTL_DROPIN" ]] && ! is_managed_sysctl_file "$SYSCTL_DROPIN"; then
        policy_conflict="файл настройки BBR/fq уже существует и не принадлежит оптимизатору"
    elif sysctl_config_has_target net.ipv4.tcp_congestion_control ||
         sysctl_config_has_target net.core.default_qdisc; then
        policy_conflict="в sysctl уже есть отдельная политика для BBR/fq; она оставлена без изменений"
    fi
    decision="$(decide_bbr_action "$CURRENT_CC" "$CURRENT_QDISC" "$policy_conflict")"
    case "$decision" in
        apply)
            SYSCTL_ACTION="apply"
            SYSCTL_REASON="BBR + fq будут включены; перед настройкой скрипт попробует загрузить модули ядра"
            ;;
        already)
            SYSCTL_ACTION="already"
            SYSCTL_REASON="уже активны BBR и fq"
            ;;
        skip:*)
            SYSCTL_ACTION="skip"
            SYSCTL_REASON="${decision#skip: }"
            ;;
        *)
            SYSCTL_ACTION="apply"
            SYSCTL_REASON="BBR + fq будут включены; перед настройкой скрипт попробует загрузить модули ядра"
            ;;
    esac
}

add_network_candidate() {
    local key="$1" current="$2" desired="$3"
    NETWORK_KEYS+=("$key")
    NETWORK_OLD_VALUES+=("$current")
    NETWORK_TUNABLES+=("$desired")
    NETWORK_LINES+=("${key} = ${desired}")
}

total_rx_queues() {
    local iface count total=0
    for iface in /sys/class/net/*; do
        [[ -e "$iface" ]] || continue
        iface="${iface##*/}"
        [[ "$iface" == "lo" ]] && continue
        count="$(count_queue_dirs "/sys/class/net/${iface}/queues" rx)"
        total=$((total + count))
    done
    printf '%s' "$total"
}

precheck_network() {
    local buffer_target current desired minimum default maximum rx_target queue_target key
    local skip_reasons="" backlog_current
    NETWORK_LINES=()
    NETWORK_KEYS=()
    NETWORK_OLD_VALUES=()
    NETWORK_TUNABLES=()
    NETWORK_ACTION="already"
    NETWORK_REASON="текущие лимиты уже не ниже безопасных ориентиров"

    if [[ -e "$NETWORK_DROPIN" || -L "$NETWORK_DROPIN" ]] && ! is_managed_sysctl_file "$NETWORK_DROPIN"; then
        NETWORK_ACTION="skip"
        NETWORK_REASON="целевой network drop-in существует, но не распознан как неизменённый файл оптимизатора"
        return
    fi
    if [[ "$MEM_TOTAL_KB" -le 0 ]]; then
        NETWORK_ACTION="skip"
        NETWORK_REASON="объём RAM не удалось определить для расчёта сетевых лимитов"
        return
    fi

    buffer_target="$(network_buffer_target "$MEM_TOTAL_KB")"
    local core_keys=(net.core.rmem_max net.core.wmem_max)
    for key in "${core_keys[@]}"; do
        current="$(sysctl -n "$key" 2>/dev/null || true)"
        if [[ ! "$current" =~ ^[0-9]+$ ]]; then
            skip_reasons+="${key}: значение недоступно; "
        elif [[ "$current" -ge "$buffer_target" ]]; then
            continue
        elif sysctl_config_has_target "$key"; then
            skip_reasons+="${key}: уже задан сторонней sysctl-политикой; "
        elif [[ "$current" != "212992" && "$current" != "4194304" ]]; then
            skip_reasons+="${key}: runtime-значение не похоже на стандартное; "
        else
            add_network_candidate "$key" "$current" "$buffer_target"
        fi
    done

    local tcp_keys=(net.ipv4.tcp_rmem net.ipv4.tcp_wmem)
    for key in "${tcp_keys[@]}"; do
        current="$(sysctl -n "$key" 2>/dev/null || true)"
        read -r minimum default maximum <<< "$current"
        if [[ ! "$minimum" =~ ^[0-9]+$ || ! "$default" =~ ^[0-9]+$ || ! "$maximum" =~ ^[0-9]+$ ]]; then
            skip_reasons+="${key}: тройка min/default/max недоступна; "
        elif [[ "$maximum" -ge "$buffer_target" ]]; then
            continue
        elif sysctl_config_has_target "$key"; then
            skip_reasons+="${key}: уже задан сторонней sysctl-политикой; "
        else
            desired="${minimum} ${default} ${buffer_target}"
            add_network_candidate "$key" "$current" "$desired"
        fi
    done

    rx_target="$(network_backlog_target "$(total_rx_queues)" "$CPU_CORES")"
    backlog_current="$(sysctl -n net.core.netdev_max_backlog 2>/dev/null || true)"
    if [[ "$rx_target" != "0" && "$backlog_current" =~ ^[0-9]+$ ]]; then
        if [[ "$backlog_current" -lt "$rx_target" ]]; then
            if sysctl_config_has_target net.core.netdev_max_backlog; then
                skip_reasons+="net.core.netdev_max_backlog: уже задан сторонней sysctl-политикой; "
            elif [[ "$backlog_current" == "1000" ]]; then
                add_network_candidate net.core.netdev_max_backlog "$backlog_current" "$rx_target"
            else
                skip_reasons+="net.core.netdev_max_backlog: runtime-значение не похоже на стандартное; "
            fi
        fi
    elif [[ "$rx_target" != "0" ]]; then
        skip_reasons+="net.core.netdev_max_backlog: значение недоступно; "
    fi

    queue_target="$(network_listen_queue_target "$MEM_TOTAL_KB" "$CPU_CORES")"
    if [[ "$queue_target" != "0" ]]; then
        current="$(sysctl -n net.core.somaxconn 2>/dev/null || true)"
        add_default_sysctl_candidate net.core.somaxconn "$current" "$queue_target" '128 1024 4096' || true
        current="$(sysctl -n net.ipv4.tcp_max_syn_backlog 2>/dev/null || true)"
        add_default_sysctl_candidate net.ipv4.tcp_max_syn_backlog "$current" "$queue_target" '128 1024 4096' || true
    fi

    current="$(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null || true)"
    add_default_sysctl_candidate net.ipv4.tcp_fastopen "$current" 3 '1' || true
    current="$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null || true)"
    add_default_sysctl_candidate net.ipv4.tcp_keepalive_time "$current" 45 '7200' || true
    current="$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null || true)"
    add_default_sysctl_candidate net.ipv4.tcp_keepalive_intvl "$current" 15 '75' || true
    current="$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null || true)"
    add_default_sysctl_candidate net.ipv4.tcp_keepalive_probes "$current" 3 '9' || true
    current="$(sysctl -n net.ipv4.tcp_fin_timeout 2>/dev/null || true)"
    add_default_sysctl_candidate net.ipv4.tcp_fin_timeout "$current" 15 '60' || true

    current="$(sysctl -n net.ipv4.ip_local_port_range 2>/dev/null || true)"
    add_default_sysctl_candidate net.ipv4.ip_local_port_range "$current" '1024 65535' '32768 60999' || true

    current="$(sysctl -n fs.file-max 2>/dev/null || true)"
    if [[ "$current" =~ ^[0-9]+$ && "$current" -lt 2097152 ]] && ! sysctl_config_has_target fs.file-max; then
        add_network_candidate fs.file-max "$current" 2097152
    fi

    if [[ "${#NETWORK_LINES[@]}" -gt 0 ]]; then
        NETWORK_ACTION="apply"
        NETWORK_REASON="адаптивные сетевые буферы и очереди; TCP keepalive, Fast Open и файловый лимит"
        [[ -n "$skip_reasons" ]] && NETWORK_REASON+="; отдельные параметры пропущены: ${skip_reasons%; }"
    elif [[ -n "$skip_reasons" ]]; then
        NETWORK_ACTION="skip"
        NETWORK_REASON="безопасно изменить не удалось: ${skip_reasons%; }"
    fi
    return 0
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

precheck_swap() {
    local active_swap=0 configured_swap=0 file_exists=0 decision
    SWAP_ACTION="skip"
    SWAP_ROOT_FS=""
    SWAP_FREE_KB=0
    if [[ "$MEM_TOTAL_KB" -le 0 ]]; then
        SWAP_REASON="объём RAM не удалось определить"
        return
    fi
    if ! command -v findmnt >/dev/null 2>&1 || ! command -v df >/dev/null 2>&1 ||
       ! command -v mkswap >/dev/null 2>&1 || ! command -v swapon >/dev/null 2>&1; then
        SWAP_REASON="не найдены инструменты для безопасного создания и проверки swap"
        return
    fi
    if [[ ! -f /etc/fstab || -L /etc/fstab ]]; then
        SWAP_REASON="/etc/fstab отсутствует или является ссылкой; постоянную запись безопасно добавить нельзя"
        return
    fi
    SWAP_ROOT_FS="$(findmnt -n -o FSTYPE --target / 2>/dev/null || true)"
    SWAP_FREE_KB="$(df -Pk / 2>/dev/null | awk 'NR==2 { print $4; exit }')"
    [[ "$SWAP_FREE_KB" =~ ^[0-9]+$ ]] || SWAP_FREE_KB=0
    if awk 'NR > 1 && NF { found=1 } END { exit !found }' /proc/swaps 2>/dev/null; then
        active_swap=1
    fi
    if awk '!/^[[:space:]]*#/ && NF >= 3 && $3 == "swap" { found=1 } END { exit !found }' /etc/fstab; then
        configured_swap=1
    fi
    [[ -e "$SWAP_FILE" || -L "$SWAP_FILE" ]] && file_exists=1
    decision="$(decide_swap_action "$MEM_TOTAL_KB" "$active_swap" "$configured_swap" "$file_exists" "$SWAP_ROOT_FS" "$SWAP_FREE_KB")"
    case "$decision" in
        apply)
            SWAP_ACTION="apply"
            SWAP_REASON="RAM не больше 2 GiB; созданный файл будет 2 GiB на ${SWAP_ROOT_FS}"
            ;;
        already)
            SWAP_ACTION="already"
            SWAP_REASON="активная подкачка уже обнаружена; существующие swap-устройства не меняются"
            ;;
        *)
            SWAP_ACTION="skip"
            SWAP_REASON="${decision#skip: }"
            ;;
    esac
}

unit_has_explicit_nofile() {
    awk '
        /^[[:space:]]*\[Service\][[:space:]]*$/ { in_service=1; next }
        /^[[:space:]]*\[/ { in_service=0 }
        in_service {
            line=$0
            sub(/^[[:space:]]*/, "", line)
            if (line ~ /^#/ || line == "") next
            if (line ~ /^LimitNOFILE[[:space:]]*=/) found=1
        }
        END { exit !found }
    '
}

manager_has_explicit_nofile() {
    awk '
        /^[[:space:]]*\[Manager\][[:space:]]*$/ { in_manager=1; next }
        /^[[:space:]]*\[/ { in_manager=0 }
        in_manager {
            line=$0
            sub(/^[[:space:]]*/, "", line)
            if (line ~ /^#/ || line == "") next
            if (line ~ /^DefaultLimitNOFILE[[:space:]]*=/) found=1
        }
        END { exit !found }
    '
}

is_managed_xui_limit_file() {
    local file="$1" active_count
    [[ -f "$file" && ! -L "$file" ]] || return 1
    managed_marker_matches "$file" || return 1
    active_count="$(awk '!/^[[:space:]]*#/ && /[^[:space:]]/ { count++ } END { print count+0 }' "$file")"
    [[ "$active_count" == "2" ]] || return 1
    grep -qxF '[Service]' "$file" && grep -qxF 'LimitNOFILE=65535' "$file"
}

precheck_xui_limit() {
    local unit_config manager_config explicit=0 unit_explicit=0 manager_explicit=0 target_conflict=0 decision manager_inspected=0
    XUI_LIMIT_SOFT=""
    XUI_LIMIT_SOFT="$(systemctl show -p LimitNOFILESoft --value x-ui.service 2>/dev/null || true)"
    unit_config="$(systemctl cat x-ui.service 2>/dev/null || true)"
    if [[ "$XUI_ACTIVE" == "1" && -z "$unit_config" ]]; then
        unit_explicit=1
    elif [[ -n "$unit_config" ]] && printf '%s\n' "$unit_config" | unit_has_explicit_nofile; then
        unit_explicit=1
    fi
    if command -v systemd-analyze >/dev/null 2>&1 &&
       manager_config="$(systemd-analyze cat-config systemd/system.conf 2>/dev/null)"; then
        manager_inspected=1
        if printf '%s\n' "$manager_config" | manager_has_explicit_nofile; then
            manager_explicit=1
        fi
    fi
    if [[ "$manager_inspected" != "1" ]]; then
        # Without the manager's effective configuration, its inherited default
        # cannot safely be distinguished from an administrator policy.
        manager_explicit=1
    fi
    if [[ -L "$XUI_LIMIT_DROPIN" || ( -e "$XUI_LIMIT_DROPIN" && ! -f "$XUI_LIMIT_DROPIN" ) ]]; then
        target_conflict=1
    elif [[ -e "$XUI_LIMIT_DROPIN" ]] && ! is_managed_xui_limit_file "$XUI_LIMIT_DROPIN"; then
        target_conflict=1
    elif is_managed_xui_limit_file "$XUI_LIMIT_DROPIN"; then
        unit_explicit=0
    fi
    if [[ "$unit_explicit" == "1" || "$manager_explicit" == "1" ]]; then
        explicit=1
    fi
    decision="$(decide_xui_limit_action "$XUI_ACTIVE" "$XUI_LIMIT_SOFT" "$explicit" "$target_conflict")"
    case "$decision" in
        apply)
            XUI_LIMIT_ACTION="apply"
            if [[ "$XUI_ACTIVE" == "1" ]]; then
                XUI_LIMIT_REASON="повысить лимит x-ui.service до 65535 для следующего запуска службы"
            else
                XUI_LIMIT_REASON="подготовить лимит 65535 для x-ui.service на случай последующей установки панели"
            fi
            ;;
        already)
            XUI_LIMIT_ACTION="already"
            XUI_LIMIT_REASON="текущий мягкий лимит уже не ниже 65535"
            ;;
        *)
            XUI_LIMIT_ACTION="skip"
            XUI_LIMIT_REASON="${decision#skip: }"
            ;;
    esac
}

precheck_conntrack() {
    local percentage
    CONNTRACK_COUNT="$(sysctl -n net.netfilter.nf_conntrack_count 2>/dev/null || true)"
    CONNTRACK_MAX="$(sysctl -n net.netfilter.nf_conntrack_max 2>/dev/null || true)"
    if [[ "$CONNTRACK_COUNT" =~ ^[0-9]+$ && "$CONNTRACK_MAX" =~ ^[0-9]+$ && "$CONNTRACK_MAX" -gt 0 ]]; then
        percentage=$((CONNTRACK_COUNT * 100 / CONNTRACK_MAX))
        if [[ "$percentage" -ge 80 ]]; then
            CONNTRACK_NOTE="${CONNTRACK_COUNT}/${CONNTRACK_MAX} (${percentage}%): близко к пределу; автоматически повышать лимит рискованно для RAM"
        else
            CONNTRACK_NOTE="${CONNTRACK_COUNT}/${CONNTRACK_MAX} (${percentage}%); значение не меняется без оценки RAM и нагрузки"
        fi
    else
        CONNTRACK_NOTE="модуль conntrack или его счётчики не обнаружены; лимит не меняется"
    fi
}

inventory_nics() {
    local iface rx tx driver
    local found=0
    for iface in /sys/class/net/*; do
        [[ -e "$iface" ]] || continue
        iface="${iface##*/}"
        [[ "$iface" == "lo" ]] && continue
        found=1
        rx="$(count_queue_dirs "/sys/class/net/${iface}/queues" rx)"
        tx="$(count_queue_dirs "/sys/class/net/${iface}/queues" tx)"
        driver="unknown/virtual"
        if [[ -e "/sys/class/net/${iface}/device/driver" ]]; then
            driver="$(basename "$(readlink -f "/sys/class/net/${iface}/device/driver" 2>/dev/null || true)")"
            [[ -n "$driver" ]] || driver="unknown"
        fi
        printf '  - %s: driver=%s, RX queues=%s, TX queues=%s\n' "$iface" "$driver" "$rx" "$tx"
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
    if [[ -n "$XUI_LIMIT_SOFT" ]]; then
        printf '  - x-ui.service LimitNOFILE soft сейчас: %s\n' "$XUI_LIMIT_SOFT"
    fi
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
        net.core.rmem_default
        net.core.wmem_default
        net.core.rmem_max
        net.core.wmem_max
        net.core.netdev_max_backlog
        net.core.somaxconn
        net.ipv4.tcp_mem
        net.ipv4.tcp_fastopen
        net.ipv4.tcp_max_syn_backlog
        net.ipv4.tcp_rmem
        net.ipv4.tcp_wmem
        net.ipv4.tcp_keepalive_time
        net.ipv4.tcp_keepalive_intvl
        net.ipv4.tcp_keepalive_probes
        net.ipv4.tcp_fin_timeout
        net.ipv4.ip_local_port_range
        net.ipv4.udp_mem
        net.ipv4.udp_rmem_min
        net.ipv4.udp_wmem_min
        net.netfilter.nf_conntrack_count
        net.netfilter.nf_conntrack_max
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
    local color_cyan="$COLOR_CYAN" color_white="$COLOR_WHITE" color_reset="$COLOR_RESET"
    if [[ ! -t 1 ]]; then
        color_cyan=""
        color_white=""
        color_reset=""
    fi
    printf '\n%s======================================================================%s\n' "$color_cyan" "$color_reset"
    printf '%s             LucX Node Optimizer — оптимизация сетевого стека%s\n' "$color_cyan" "$color_reset"
    printf '%s======================================================================%s\n' "$color_cyan" "$color_reset"
    printf '\n%sОС: %s (ID=%s)%s\n' "$color_white" "$OS_PRETTY" "$OS_ID" "$color_reset"
    printf '%sЯдро: %s; CPU: %s (%s потоков); RAM: %s%s\n' "$color_white" "$KERNEL" "$CPU_MODEL" "$CPU_CORES" "$MEM_TOTAL" "$color_reset"
    printf '%sСетевые адаптеры и очереди:%s\n' "$color_white" "$color_reset"
    inventory_nics
}

print_plan() {
    printf '\n%sАвтонастройка Debian/Ubuntu для VLESS/Xray, AmneziaWG и других TCP/UDP VPN.%s\n' "$COLOR_YELLOW" "$COLOR_RESET"
    printf '%sУстановленная панель для работы не требуется. После плана нажмите Enter, чтобы применить настройки.%s\n\n' "$COLOR_YELLOW" "$COLOR_RESET"
    printf '%sПлан действий:%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Попробую включить BBR + fq и сохраню настройки для следующей загрузки, если нет конфликта.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Подберу TCP/UDP-буферы и очереди по RAM, CPU и числу RX-очередей.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Настрою TCP Fast Open, keepalive и общий лимит файловых дескрипторов.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Подготовлю LimitNOFILE=65535 для x-ui.service, если не задано другое значение.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Создам swap 2 GiB при RAM до 2 GiB, если его ещё нет и подходят диск с файловой системой.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Выполню apt update, apt upgrade -y и apt autoclean.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Ограничу journald до 200 MiB, если лимит ещё не задан, и сохраню резервные копии.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '%s  • Не буду менять SSH, firewall, маршруты, DNS и конфигурацию VPN/панели.%s\n' "$COLOR_WHITE" "$COLOR_RESET"
    printf '\n%sВажно: apt upgrade нельзя откатить этим скриптом.%s\n' "$COLOR_YELLOW" "$COLOR_RESET"
}

confirm_default_yes() {
    local prompt="$1" answer=""
    read -r -p "${COLOR_YELLOW}${prompt} [Y/n] ${COLOR_RESET}" answer </dev/tty || return 1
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
    local temporary line
    install -d -m 755 "$(dirname "$SYSCTL_DROPIN")"
    temporary="$(mktemp "${SYSCTL_DROPIN}.tmp.XXXXXX")"
    {
        printf '%s\n' "$MANAGED_MARKER"
        for line in "${SYSCTL_LINES[@]}"; do
            printf '%s\n' "$line"
        done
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

write_network_dropin() {
    local temporary line
    install -d -m 755 "$(dirname "$NETWORK_DROPIN")"
    temporary="$(mktemp "${NETWORK_DROPIN}.tmp.XXXXXX")"
    {
        printf '%s\n' "$MANAGED_MARKER"
        for line in "${NETWORK_LINES[@]}"; do
            printf '%s\n' "$line"
        done
    } > "$temporary"
    chmod 644 "$temporary"
    chown root:root "$temporary"
    mv -f -- "$temporary" "$NETWORK_DROPIN"
}

write_xui_limit_dropin() {
    local temporary
    install -d -m 755 "$(dirname "$XUI_LIMIT_DROPIN")"
    temporary="$(mktemp "${XUI_LIMIT_DROPIN}.tmp.XXXXXX")"
    {
        printf '%s\n' "$MANAGED_MARKER"
        printf '%s\n' '[Service]' 'LimitNOFILE=65535'
    } > "$temporary"
    chmod 644 "$temporary"
    chown root:root "$temporary"
    mv -f -- "$temporary" "$XUI_LIMIT_DROPIN"
}

build_swap_candidate() {
    local temporary="$1"
    if command -v fallocate >/dev/null 2>&1 && fallocate -l "$((SWAP_SIZE_KB / 1024))M" "$temporary" 2>/dev/null; then
        chmod 600 "$temporary"
        if mkswap "$temporary" >/dev/null 2>&1; then
            return 0
        fi
    fi
    if ! dd if=/dev/zero of="$temporary" bs=1M count="$((SWAP_SIZE_KB / 1024))" status=progress; then
        return 1
    fi
    chmod 600 "$temporary"
    mkswap "$temporary" >/dev/null 2>&1
}

apply_swap() {
    local temporary="" fstab_temporary="" fstab_backup="" fstab_updated=0
    temporary="$(mktemp /swapfile.lucx-node-optimizer.XXXXXX)" || return 1
    if ! build_swap_candidate "$temporary"; then
        printf 'Не удалось подготовить swap-файл.\n' >&2
        rm -f -- "$temporary"
        return 1
    fi
    chown root:root "$temporary"
    if [[ -e "$SWAP_FILE" || -L "$SWAP_FILE" ]] ||
       ! mv -Tn -- "$temporary" "$SWAP_FILE" ||
       [[ -e "$temporary" || ! -f "$SWAP_FILE" || -L "$SWAP_FILE" ]]; then
        rm -f -- "$temporary"
        printf 'Путь %s уже занят; существующий файл не перезаписан.\n' "$SWAP_FILE" >&2
        return 1
    fi
    temporary=""
    if ! swapon "$SWAP_FILE"; then
        # fallocate can produce unsupported extents on some filesystems; retry with a fully written file.
        rm -f -- "$SWAP_FILE"
        temporary="$(mktemp /swapfile.lucx-node-optimizer.XXXXXX)" || return 1
        if ! dd if=/dev/zero of="$temporary" bs=1M count="$((SWAP_SIZE_KB / 1024))" status=progress; then
            rm -f -- "$temporary"
            return 1
        fi
        chmod 600 "$temporary"
        chown root:root "$temporary"
        if ! mkswap "$temporary" >/dev/null 2>&1 ||
           [[ -e "$SWAP_FILE" || -L "$SWAP_FILE" ]] ||
           ! mv -Tn -- "$temporary" "$SWAP_FILE" ||
           [[ -e "$temporary" || ! -f "$SWAP_FILE" || -L "$SWAP_FILE" ]] ||
           ! swapon "$SWAP_FILE"; then
            rm -f -- "$temporary" "$SWAP_FILE"
            return 1
        fi
        temporary=""
    fi

    fstab_backup="$(backup_target /etc/fstab)" || {
        swapoff "$SWAP_FILE" >/dev/null 2>&1 || true
        rm -f -- "$SWAP_FILE"
        return 1
    }
    fstab_temporary="$(mktemp /etc/fstab.lucx-node-optimizer.XXXXXX)" || {
        swapoff "$SWAP_FILE" >/dev/null 2>&1 || true
        rm -f -- "$SWAP_FILE"
        return 1
    }
    if ! cp -p /etc/fstab "$fstab_temporary" ||
       ! printf '\n/swapfile none swap sw 0 0\n' >> "$fstab_temporary" ||
       ! mv -- "$fstab_temporary" /etc/fstab; then
        rm -f -- "$fstab_temporary"
        swapoff "$SWAP_FILE" >/dev/null 2>&1 || true
        rm -f -- "$SWAP_FILE"
        return 1
    fi
    fstab_temporary=""
    fstab_updated=1
    if ! grep -Eq '^[[:space:]]*/swapfile[[:space:]]+none[[:space:]]+swap[[:space:]]' /etc/fstab ||
       ! awk 'NR > 1 && $1 == "/swapfile" { found=1 } END { exit !found }' /proc/swaps; then
        if [[ "$fstab_updated" == "1" ]]; then
            restore_target /etc/fstab "$fstab_backup"
        fi
        swapoff "$SWAP_FILE" >/dev/null 2>&1 || true
        rm -f -- "$SWAP_FILE"
        return 1
    fi
    return 0
}

verify_journal() {
    local config value
    systemctl is-active --quiet systemd-journald.service || return 1
    config="$(systemd-analyze cat-config systemd/journald.conf 2>/dev/null)" || return 1
    value="$(printf '%s\n' "$config" | journal_value_from_stream)"
    [[ "$value" == "200M" ]]
}

apply_sysctl() {
    local old_cc="$CURRENT_CC" old_qdisc="$CURRENT_QDISC" backup="" current_cc current_qdisc
    SYSCTL_LINES=(
        "-net.core.default_qdisc = fq"
        "-net.ipv4.tcp_congestion_control = bbr"
    )
    if command -v modprobe >/dev/null 2>&1; then
        modprobe tcp_bbr >/dev/null 2>&1 || true
        modprobe sch_fq >/dev/null 2>&1 || true
    fi

    # Always try both. If this kernel rejects either setting, continue with
    # the independent network, journal, and package tuning.
    sysctl -w net.core.default_qdisc=fq >/dev/null 2>&1 || true
    sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || true
    current_qdisc="$(sysctl -n net.core.default_qdisc 2>/dev/null | tr -d '[:space:]' || true)"
    current_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null | tr -d '[:space:]' || true)"
    if ! backup="$(backup_target "$SYSCTL_DROPIN")"; then
        [[ -n "$old_qdisc" ]] && sysctl -w "net.core.default_qdisc=${old_qdisc}" >/dev/null 2>&1 || true
        [[ -n "$old_cc" ]] && sysctl -w "net.ipv4.tcp_congestion_control=${old_cc}" >/dev/null 2>&1 || true
        return 1
    fi
    if ! write_sysctl_dropin || ! is_managed_sysctl_file "$SYSCTL_DROPIN"; then
        printf 'Не удалось сохранить и проверить поддержанные настройки BBR/fq.\n' >&2
        [[ -n "$old_qdisc" ]] && sysctl -w "net.core.default_qdisc=${old_qdisc}" >/dev/null 2>&1 || true
        [[ -n "$old_cc" ]] && sysctl -w "net.ipv4.tcp_congestion_control=${old_cc}" >/dev/null 2>&1 || true
        restore_target "$SYSCTL_DROPIN" "$backup"
        return 1
    fi
    if [[ "$current_qdisc" == "fq" && "$current_cc" == "bbr" ]]; then
        SYSCTL_ACTION="apply"
        SYSCTL_REASON="BBR и fq применены и сохранены"
    elif [[ "$current_qdisc" == "fq" || "$current_cc" == "bbr" ]]; then
        SYSCTL_ACTION="partial"
        SYSCTL_REASON="ядро приняло часть настроек; обе сохранены для загрузки и следующей попытки"
    else
        SYSCTL_ACTION="skip"
        SYSCTL_REASON="ядро пока не приняло BBR/fq; обе настройки сохранены для повторной попытки после перезагрузки"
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

apply_network() {
    local backup="" index restore_index key desired current normalized_desired
    backup="$(backup_target "$NETWORK_DROPIN")"
    if ! write_network_dropin; then
        printf 'Не удалось записать network sysctl drop-in.\n' >&2
        restore_target "$NETWORK_DROPIN" "$backup"
        return 1
    fi
    for index in "${!NETWORK_KEYS[@]}"; do
        key="${NETWORK_KEYS[$index]}"
        desired="${NETWORK_TUNABLES[$index]}"
        if ! sysctl -w "${key}=${desired}" >/dev/null; then
            printf 'Не удалось применить %s; восстанавливаю прежние значения.\n' "$key" >&2
            for ((restore_index = index - 1; restore_index >= 0; restore_index--)); do
                sysctl -w "${NETWORK_KEYS[$restore_index]}=${NETWORK_OLD_VALUES[$restore_index]}" >/dev/null 2>&1 || true
            done
            restore_target "$NETWORK_DROPIN" "$backup"
            return 1
        fi
        current="$(sysctl -n "$key" 2>/dev/null | tr -d '[:space:]' || true)"
        normalized_desired="${desired//[[:space:]]/}"
        if [[ "$current" != "$normalized_desired" ]]; then
            printf 'Проверка %s не прошла; восстанавливаю прежние значения.\n' "$key" >&2
            for ((restore_index = index; restore_index >= 0; restore_index--)); do
                sysctl -w "${NETWORK_KEYS[$restore_index]}=${NETWORK_OLD_VALUES[$restore_index]}" >/dev/null 2>&1 || true
            done
            restore_target "$NETWORK_DROPIN" "$backup"
            return 1
        fi
    done
    return 0
}

apply_xui_limit() {
    local backup="" actual_limit load_state
    backup="$(backup_target "$XUI_LIMIT_DROPIN")"
    if ! write_xui_limit_dropin || ! systemctl daemon-reload; then
        printf 'Не удалось загрузить x-ui.service drop-in.\n' >&2
        restore_target "$XUI_LIMIT_DROPIN" "$backup"
        systemctl daemon-reload >/dev/null 2>&1 || true
        return 1
    fi
    load_state="$(systemctl show -p LoadState --value x-ui.service 2>/dev/null || true)"
    actual_limit="$(systemctl show -p LimitNOFILESoft --value x-ui.service 2>/dev/null || true)"
    if [[ "$load_state" == "not-found" ]]; then
        if is_managed_xui_limit_file "$XUI_LIMIT_DROPIN"; then
            return 0
        fi
    elif [[ "$actual_limit" == "65535" ]]; then
        return 0
    fi
    if [[ "$load_state" == "not-found" || "$actual_limit" != "65535" ]]; then
        printf 'Проверка LimitNOFILE=65535 не прошла; восстанавливаю прежний drop-in.\n' >&2
        restore_target "$XUI_LIMIT_DROPIN" "$backup"
        systemctl daemon-reload >/dev/null 2>&1 || true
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
    printf '\n==> apt update\n'
    if ! DEBIAN_FRONTEND=noninteractive apt update; then
        printf 'apt update завершился с ошибкой. Остальные изменения пропущены.\n' >&2
        return 1
    fi
    printf '\n==> apt upgrade -y\n'
    if ! DEBIAN_FRONTEND=noninteractive apt upgrade -y \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold; then
        printf 'apt upgrade завершился с ошибкой. Остальные изменения пропущены.\n' >&2
        return 1
    fi
    printf '\n==> apt autoclean\n'
    if ! DEBIAN_FRONTEND=noninteractive apt autoclean; then
        printf 'apt autoclean завершился с ошибкой. Остальные изменения пропущены.\n' >&2
        return 1
    fi
    printf '\nПакеты обновлены.\n'
    return 0
}

write_final_summary() {
    printf '\nПроверка завершена.\n'
    printf 'Резервная папка и инвентаризация: %s\n' "$BACKUP_DIR"
    [[ "$SWAP_ACTION" == "created" ]] && printf 'Swap: файл 2 GiB включён и добавлен в /etc/fstab.\n'
    [[ "$SWAP_ACTION" == "apply" ]] && printf 'Swap: файл 2 GiB включён и добавлен в /etc/fstab.\n'
    [[ "$SWAP_ACTION" == "already" ]] && printf 'Swap: существующая подкачка оставлена без изменений.\n'
    [[ "$SWAP_ACTION" == "skip" ]] && printf 'Swap: новый файл не создан — %s.\n' "$SWAP_REASON"
    [[ "$SYSCTL_ACTION" == "apply" ]] && printf 'BBR/fq: применены и проверены.\n'
    [[ "$SYSCTL_ACTION" == "already" ]] && printf 'BBR/fq: уже были активны.\n'
    [[ "$SYSCTL_ACTION" == "partial" || "$SYSCTL_ACTION" == "skip" ]] && printf 'BBR/fq: %s.\n' "$SYSCTL_REASON"
    [[ "$NETWORK_ACTION" == "apply" ]] && printf 'Сетевые лимиты: применены и проверены.\n'
    [[ "$NETWORK_ACTION" == "already" ]] && printf 'Сетевые лимиты: текущие значения уже не ниже расчётных ориентиров.\n'
    [[ "$NETWORK_ACTION" == "skip" ]] && printf 'Сетевые лимиты: пропущены — %s.\n' "$NETWORK_REASON"
    [[ "$JOURNAL_ACTION" == "apply" ]] && printf 'journald SystemMaxUse=200M: применён и проверен.\n'
    [[ "$JOURNAL_ACTION" == "already" ]] && printf 'journald SystemMaxUse=200M: уже был задан.\n'
    [[ "$JOURNAL_ACTION" == "skip" ]] && printf 'journald: пропущен — %s.\n' "$JOURNAL_REASON"
    [[ "$XUI_LIMIT_ACTION" == "apply" ]] && printf 'x-ui.service LimitNOFILE=65535 настроен для следующего старта службы.\n'
    [[ "$XUI_LIMIT_ACTION" == "already" ]] && printf 'x-ui.service: текущий LimitNOFILE уже достаточен.\n'
    [[ "$XUI_LIMIT_ACTION" == "skip" ]] && printf 'x-ui.service LimitNOFILE: пропущен — %s.\n' "$XUI_LIMIT_REASON"
    [[ "$CONNTRACK_NOTE" == *"близко к пределу"* ]] && printf 'Внимание: таблица conntrack заполнена близко к пределу; её максимум скрипт не менял.\n'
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
    if [[ ! -t 1 || ! -r /dev/tty || ! -w /dev/tty ]]; then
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
    MEM_TOTAL_KB="$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo 2>/dev/null)"
    [[ "$MEM_TOTAL_KB" =~ ^[0-9]+$ ]] || MEM_TOTAL_KB=0
    MEM_TOTAL="$(awk -v memory_kb="$MEM_TOTAL_KB" 'BEGIN { if (memory_kb > 0) printf "%.1f GiB", memory_kb/1024/1024; else print "unknown" }')"
    detect_services
    precheck_sysctl
    precheck_network
    precheck_journal
    precheck_swap
    precheck_xui_limit
    precheck_conntrack

    configure_colors
    print_snapshot
    print_plan
    if ! confirm_default_yes 'Применить настройки?'; then
        printf 'Отменено; изменения не внесены.\n'
        return 0
    fi

    if ! make_backup_dir; then
        printf 'Не удалось создать защищённую папку резервных копий.\n' >&2
        return 1
    fi
    printf '\nСохраняю резервные копии и снимок настроек...\n'
    write_inventory_files
    if [[ "$SWAP_ACTION" == "apply" ]]; then
        printf '\nСоздаю файл подкачки 2 GiB...\n'
        if ! apply_swap; then
            SWAP_ACTION="skip"
            SWAP_REASON="создание или проверка завершились ошибкой; APT и остальные изменения отменены"
            write_final_summary
            printf 'Дальнейшие действия остановлены после ошибки создания swap.\n' >&2
            return 1
        fi
        SWAP_ACTION="created"
        SWAP_REASON="файл 2 GiB включён и добавлен в /etc/fstab"
    fi
    if ! run_apt_updates; then
        printf '\nИзменения sysctl, journald и systemd-лимитов пропущены. Резервная инвентаризация: %s\n' "$BACKUP_DIR" >&2
        return 1
    fi

    printf '\nПроверяю и применяю системные настройки...\n'
    # Re-check after APT because a package may have added a system policy.
    precheck_sysctl
    precheck_network
    precheck_journal
    precheck_xui_limit
    precheck_conntrack
    if [[ "$SYSCTL_ACTION" == "apply" ]] && ! apply_sysctl; then
        failure=1
        SYSCTL_ACTION="skip"
        SYSCTL_REASON="ошибка применения или проверки; прежние значения восстановлены, если это удалось"
    fi
    if [[ "$NETWORK_ACTION" == "apply" ]] && ! apply_network; then
        failure=1
        NETWORK_ACTION="skip"
        NETWORK_REASON="ошибка применения или проверки; прежние значения восстановлены, если это удалось"
    fi
    if [[ "$JOURNAL_ACTION" == "apply" ]] && ! apply_journal; then
        failure=1
        JOURNAL_ACTION="skip"
        JOURNAL_REASON="ошибка применения или проверки; прежний файл восстановлен, если это удалось"
    fi
    if [[ "$XUI_LIMIT_ACTION" == "apply" ]] && ! apply_xui_limit; then
        failure=1
        XUI_LIMIT_ACTION="skip"
        XUI_LIMIT_REASON="ошибка загрузки или проверки systemd drop-in; исходный файл восстановлен, если это удалось"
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

if [[ "${BASH_SOURCE[0]-}" == "$0" || -z "${BASH_SOURCE[0]-}" ]]; then
    main "$@"
fi

#!/usr/bin/env bash
# LucX Node Optimizer (Aggressive)
# Быстрая и надёжная подготовка ноды под VPN / Xray / LucX-UI
set -Eeuo pipefail

VERSION="0.2.1-aggressive"
SYSCTL_FILE="/etc/sysctl.d/99-lucx-node-aggressive.conf"
LIMITS_FILE="/etc/security/limits.d/99-nofile.conf"
SYSTEMD_LIMIT="/etc/systemd/system.conf.d/99-nofile.conf"
JOURNAL_DROPIN="/etc/systemd/journald.conf.d/90-lucx-journal.conf"
SWAP_FILE="/swapfile"
SWAP_SIZE_MB=2048

CYAN='\033[1;36m'
YELLOW='\033[1;33m'
GREEN='\033[1;32m'
RESET='\033[0m'

clear
echo -e "${CYAN}"
echo "=============================================================="
echo "           LucX Node Optimizer (Aggressive) v${VERSION}"
echo "=============================================================="
echo -e "${RESET}"
echo -e "${YELLOW}Будут выполнены следующие действия:${RESET}"
echo
echo "  • Обновление системы (apt update && upgrade + очистка)"
echo "  • Установка UFW (без включения)"
echo "  • Ограничение journald до 200 МБ"
echo "  • Создание SWAP 2 ГБ (всегда) + swappiness=10"
echo "  • Лимит открытых файлов nofile = 1 048 576"
echo "  • Включение BBR + FQ"
echo "  • TCP Fast Open"
echo "  • Высокие очереди соединений (somaxconn и др. = 65535)"
echo "  • Агрессивные сетевые буферы (16 МБ)"
echo "  • tcp_tw_reuse, быстрый keepalive, mtu probing и др."
echo
echo -e "${YELLOW}Применить настройки? [Y/n]:${RESET} "
read -r answer < /dev/tty
answer=${answer:-Y}

if [[ ! "$answer" =~ ^[Yy]$ ]]; then
    echo
    echo "Отменено пользователем."
    exit 0
fi

echo
echo -e "${GREEN}→ Начинаю применение настроек...${RESET}"
echo

# Проверка root
if [[ $EUID -ne 0 ]]; then
    echo "Ошибка: скрипт нужно запускать от root (sudo)."
    exit 1
fi

# --- 1. Обновление системы ---
echo "[1/7] Обновление пакетов..."
export DEBIAN_FRONTEND=noninteractive
apt update -qq
apt upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"
apt autoclean -y
apt autoremove -y

# --- 2. UFW ---
echo "[2/7] Установка UFW (без активации)..."
if ! dpkg -s ufw >/dev/null 2>&1; then
    apt install -y ufw
fi

# --- 3. Journald ---
echo "[3/7] Ограничение journald..."
mkdir -p /etc/systemd/journald.conf.d
cat > "$JOURNAL_DROPIN" << 'EOF'
[Journal]
SystemMaxUse=200M
EOF
systemctl restart systemd-journald || true

# --- 4. SWAP ---
echo "[4/7] Настройка SWAP 2 ГБ..."
if ! swapon --show | grep -q "$SWAP_FILE"; then
    if [[ -f "$SWAP_FILE" ]]; then
        echo "  /swapfile уже существует, пропускаю создание."
    else
        fallocate -l ${SWAP_SIZE_MB}M "$SWAP_FILE" || dd if=/dev/zero of="$SWAP_FILE" bs=1M count=$SWAP_SIZE_MB status=progress
        chmod 600 "$SWAP_FILE"
        mkswap "$SWAP_FILE"
        swapon "$SWAP_FILE"
        if ! grep -q "$SWAP_FILE" /etc/fstab; then
            echo "$SWAP_FILE none swap sw 0 0" >> /etc/fstab
        fi
        echo "  SWAP 2 ГБ создан и подключён."
    fi
else
    echo "  SWAP уже активен."
fi

sysctl -w vm.swappiness=10 >/dev/null || true

# --- 5. Лимиты nofile ---
echo "[5/7] Лимиты открытых файлов (1M)..."
cat > "$LIMITS_FILE" << 'EOF'
* soft nofile 1048576
* hard nofile 1048576
root soft nofile 1048576
root hard nofile 1048576
EOF

mkdir -p /etc/systemd/system.conf.d
cat > "$SYSTEMD_LIMIT" << 'EOF'
[Manager]
DefaultLimitNOFILE=1048576
EOF

mkdir -p /etc/systemd/user.conf.d
cat > /etc/systemd/user.conf.d/99-nofile.conf << 'EOF'
[Manager]
DefaultLimitNOFILE=1048576
EOF

# --- 6. Sysctl ---
echo "[6/7] Применение сетевых оптимизаций..."
modprobe tcp_bbr 2>/dev/null || true
modprobe sch_fq 2>/dev/null || true

cat > "$SYSCTL_FILE" << 'EOF'
# === LucX Node Aggressive Tune ===

# BBR + FQ
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr

# TCP Fast Open
net.ipv4.tcp_fastopen = 3

# Высокие очереди
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.core.netdev_max_backlog = 65535

# Файловый лимит
fs.file-max = 2097152

# Keepalive
net.ipv4.tcp_keepalive_time = 45
net.ipv4.tcp_keepalive_intvl = 15
net.ipv4.tcp_keepalive_probes = 3

# TIME_WAIT
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_max_tw_buckets = 2000000

# Порты
net.ipv4.ip_local_port_range = 1024 65535

# Буферы 16 МБ
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216

# Дополнительно
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_notsent_lowat = 16384

# UDP / общие буферы
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576

# Conntrack
net.netfilter.nf_conntrack_max = 1048576
net.netfilter.nf_conntrack_tcp_timeout_established = 600

# SWAP
vm.swappiness = 10
EOF

sysctl --system >/dev/null 2>&1 || sysctl -p "$SYSCTL_FILE" || true

# --- 7. Финал ---
echo "[7/7] Перезагрузка конфигурации systemd..."
systemctl daemon-reload
systemctl daemon-reexec || true

echo
echo -e "${GREEN}==============================================================${RESET}"
echo -e "${GREEN}  Настройки успешно применены!${RESET}"
echo -e "${GREEN}==============================================================${RESET}"
echo
echo "Для полного применения всех параметров (особенно лимитов nofile)"
echo "рекомендуется перезагрузить сервер."
echo
echo -e "${YELLOW}Перезагрузить сервер сейчас? [Y/n]:${RESET} "
read -r reboot_answer < /dev/tty
reboot_answer=${reboot_answer:-Y}

if [[ "$reboot_answer" =~ ^[Yy]$ ]]; then
    echo
    echo "Перезагрузка..."
    sleep 1
    reboot
else
    echo
    echo "Перезагрузка отложена."
    echo "Не забудь позже выполнить: reboot"
    echo
fi

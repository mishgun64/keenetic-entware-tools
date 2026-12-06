#!/bin/sh
# Первоначальная настройка Keenetic + Entware
# Запуск: sh setup-entware.sh (от root, из интерактивного терминала)

set -eu

SSH_KEY_DEFAULT='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOrAkVqWbPt82Bc0CRPjzGgvpVqmuqkdAQLjZQwxgoVd heimc@DESKTOP-LSDOR4T'
AUTH_KEYS=/opt/etc/dropbear/authorized_keys

log() { printf '\n==> %s\n' "$*"; }

[ "$(id -u)" -eq 0 ] || { echo "Нужен root" >&2; exit 1; }
[ -x /opt/bin/opkg ] || { echo "Entware (/opt/bin/opkg) не найден" >&2; exit 1; }

export PATH=/opt/bin:/opt/sbin:$PATH

# 1. SSH-ключ
log "SSH-ключ -> $AUTH_KEYS"
printf 'Вставьте свой SSH-ключ (Enter — использовать ключ по умолчанию):\n> '
read -r SSH_KEY_INPUT || SSH_KEY_INPUT=''
SSH_KEY="${SSH_KEY_INPUT:-$SSH_KEY_DEFAULT}"
case "$SSH_KEY" in
    ssh-*|ecdsa-*|sk-*) ;;
    *) echo "Похоже, это не публичный SSH-ключ: $SSH_KEY" >&2; exit 1 ;;
esac
mkdir -p "$(dirname "$AUTH_KEYS")"
touch "$AUTH_KEYS"
grep -qxF "$SSH_KEY" "$AUTH_KEYS" || echo "$SSH_KEY" >> "$AUTH_KEYS"
chmod 700 "$(dirname "$AUTH_KEYS")"
chmod 600 "$AUTH_KEYS"

# 2. Пароль root (по запросу)
log "Пароль root"
printf 'Сменить пароль root? [y/N] '
read -r ans || ans=n
case "$ans" in
    y|Y|yes|YES) passwd root ;;
    *) echo "Пропущено" ;;
esac

# 3. Cron: нужна ли задача автообновления с перезагрузкой?
log "Cron: автообновление пакетов + reboot"
printf 'Установить cron-задачу (ежедневно 07:00: opkg update/upgrade + reboot)? [y/N] '
read -r ans || ans=n
case "$ans" in
    y|Y|yes|YES) INSTALL_CRON=1 ;;
    *) INSTALL_CRON=0 ;;
esac

# 4. Пакеты
log "Установка пакетов"
opkg update
if [ "$INSTALL_CRON" -eq 1 ]; then
    opkg install cron
fi
opkg install nmap neovim htop

# 5. Алиасы root
log "Алиасы"
PROFILE="${HOME:-/opt/root}/.profile"
mkdir -p "$(dirname "$PROFILE")"
touch "$PROFILE"
grep -qxF "alias v='nvim'" "$PROFILE" || echo "alias v='nvim'" >> "$PROFILE"
grep -qxF "alias ll='ls -lh'" "$PROFILE" || echo "alias ll='ls -lah'" >> "$PROFILE"

# 6. Cron: ежедневно в 07:00 opkg update+upgrade, затем reboot
if [ "$INSTALL_CRON" -eq 1 ]; then
    log "Cron daily 07:00: opkg update/upgrade + reboot"
    mkdir -p /opt/etc/cron.daily /opt/var/log /opt/var/lock
cat > /opt/etc/cron.daily/opkg-upgrade <<'EOF'
#!/bin/sh
# Ежедневно: опрос и обновление пакетов, затем reboot.
# reboot — если opkg отработал без реальных ошибок.
# Конфликты conffile (resolve_conffiles) дают rc!=0, но апгрейд применяется,
# поэтому rc сам по себе ребут не блокирует.
LOG=/opt/var/log/opkg-upgrade.log
LOCK=/opt/var/lock/opkg-upgrade
OUT=/opt/var/log/opkg-upgrade.last

if ! mkdir "$LOCK" 2>/dev/null; then
    echo "=== $(date '+%Y-%m-%d %H:%M:%S') skip: предыдущий запуск ещё идёт" >> "$LOG"
    exit 0
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT INT TERM HUP

{
    echo "=== $(date '+%Y-%m-%d %H:%M:%S') start"
    /opt/bin/opkg update && /opt/bin/opkg upgrade
    rc=$?
    echo "=== $(date '+%Y-%m-%d %H:%M:%S') rc=$rc"
} > "$OUT" 2>&1
cat "$OUT" >> "$LOG"

if grep -Eqi 'opkg_conf_load|Cannot install|Cannot satisfy|No space left|Failed to download' "$OUT"; then
    echo "=== reboot пропущен: ошибки opkg (см. $LOG)" >> "$LOG"
    exit 1
fi
if [ "$rc" -ne 0 ] && ! grep -q 'resolve_conffiles' "$OUT"; then
    echo "=== reboot пропущен: opkg rc=$rc без обновления (см. $LOG)" >> "$LOG"
    exit 1
fi

echo "=== reboot" >> "$LOG"
/sbin/reboot
EOF
    chmod +x /opt/etc/cron.daily/opkg-upgrade

    CRONTAB=/opt/etc/crontab
    touch "$CRONTAB"
    # run-parts cron.daily -> 07:00 (минута и час — первые два поля)
    sed -i '/cron\.daily/ s/^[0-9][0-9]* [0-9][0-9]*/00 7/' "$CRONTAB"
    # отдельная задача reboot больше не нужна (убьёт daily-задачу в процессе)
    sed -i '\#^0 7 \* \* \* root /sbin/reboot$#d' "$CRONTAB"

    [ -x /opt/etc/init.d/S10cron ] && /opt/etc/init.d/S10cron restart || true
else
    echo "Cron-задача не установлена"
fi

# 7. nfqws2-keenetic + nfqws-keenetic-web
log "nfqws2-keenetic / nfqws-keenetic-web"
opkg update
opkg install ca-certificates wget-ssl
opkg remove wget-nossl || true
mkdir -p /opt/etc/opkg
echo "src/gz nfqws2-keenetic https://nfqws.github.io/nfqws2-keenetic/all" > /opt/etc/opkg/nfqws2-keenetic.conf
echo "src/gz nfqws-keenetic-web https://nfqws.github.io/nfqws-keenetic-web/all" > /opt/etc/opkg/nfqws-keenetic-web.conf
opkg update
opkg install nfqws2-keenetic
opkg install nfqws-keenetic-web

log "Готово"
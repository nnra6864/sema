#!/bin/sh
# Installs sema. Run as: sudo sh ~/Packages/sema/install.sh
# Safe to run again: it updates scripts and units, and never overwrites your config or token.
# Modules are turned on or off to match MODULES in /etc/sema/config.
set -eu
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "Run with sudo" >&2; exit 1; }

CONFIG=/etc/sema/config
ALL_MODULES="zed smartd onfailure smart-textfile ssh-guard"
PAM_LINE='account   required  pam_exec.so stdout quiet /usr/local/bin/ssh-guard pam'
SMARTD_LINE='DEVICESCAN -a -n standby,q -s (S/../.././02|L/../15/./03) -m <nomailer> -M exec /usr/local/bin/matrix-notify'

# --- core: matrix-notify and the config ---------------------------------------------------------

install -Dm755 matrix-notify /usr/local/bin/matrix-notify

# Migrate from the old location (sema used to keep its config in /etc/matrix-notify)
if [ -d /etc/matrix-notify ] && [ ! -e /etc/sema ]; then
    mv /etc/matrix-notify /etc/sema
    sed -i 's#/etc/matrix-notify/#/etc/sema/#g' /etc/sema/config
    echo "Moved /etc/matrix-notify to /etc/sema"
fi
install -d -m700 /etc/sema
[ -f "$CONFIG" ] || install -m600 config.example "$CONFIG"

# Add settings that older configs don't have yet (never changes existing values)
add_setting() { # KEY VALUE COMMENT
    grep -q "^$1=" "$CONFIG" || printf '\n# %s\n%s=%s\n' "$3" "$1" "$2" >> "$CONFIG"
}
add_setting MENTION '"@room"' 'Who gets pinged on urgent alerts: @room, a user ID, or "" for nobody'
add_setting MODULES "\"$ALL_MODULES\"" "Active modules: $ALL_MODULES (run install.sh again after changing)"
add_setting SSH_GUARD_TIMEOUT 90 'ssh-guard: seconds to answer'
add_setting SSH_GUARD_TRUST_HOURS 12 'ssh-guard: hours an approved user@IP skips approval, -1 = forever'
add_setting SSH_GUARD_BAN_HOURS -1 'ssh-guard: hours a denied IP stays banned, -1 = until lifted'

# Read MODULES without executing the config
MODULES=$(sed -n 's/^MODULES=["'\'']\{0,1\}\([^"'\'']*\).*/\1/p' "$CONFIG" | tail -n1)
for m in $MODULES; do
    case " $ALL_MODULES " in *" $m "*) ;; *) echo "!! Unknown module '$m' in MODULES, ignoring it" ;; esac
done
want() { case " $MODULES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# Retired: matrix-health (replaced by Prometheus + Alertmanager)
if [ -e /etc/systemd/system/matrix-health.timer ]; then
    systemctl disable --now matrix-health.timer || true
    rm -f /etc/systemd/system/matrix-health.timer /etc/systemd/system/matrix-health.service /usr/local/bin/matrix-health
    rm -rf /var/lib/matrix-health
fi

# --- zed ------------------------------------------------------------------------------------------
# ZED sends its "emails" through matrix-notify. The block is appended so it overrides the defaults above it.

ZEDRC=/etc/zfs/zed.d/zed.rc
zed_remove() {
    # The current block (between markers) and the block from older sema versions
    sed -i -e '/^# >>> sema/,/^# <<< sema/d' \
           -e '/^# Matrix alerts through matrix-notify/,/^ZED_NOTIFY_VERBOSE=1$/d' "$ZEDRC"
}
if [ -f "$ZEDRC" ]; then
    zed_remove
    if want zed; then
        cat >> "$ZEDRC" <<'EOF'
# >>> sema: ZFS alerts through matrix-notify (managed by sema/install.sh)
ZED_EMAIL_ADDR="matrix"
ZED_EMAIL_PROG="/usr/local/bin/matrix-notify"
ZED_EMAIL_OPTS="-s '@SUBJECT@'"
# Also report successful scrubs and resilvers, not just problems
ZED_NOTIFY_VERBOSE=1
# <<< sema
EOF
    fi
    systemctl restart zfs-zed
fi

# --- smartd ---------------------------------------------------------------------------------------
# Short self-test daily at 02:00, long self-test on the 15th at 03:00 (away from the monthly scrub).
# -n standby,q leaves sleeping disks alone.

if [ -f /etc/smartd.conf ]; then
    if want smartd; then
        if ! grep -q 'matrix-notify' /etc/smartd.conf; then
            if grep -qx 'DEVICESCAN' /etc/smartd.conf; then
                cp /etc/smartd.conf /etc/smartd.conf.bak
                # '#' as the sed delimiter: the line itself contains | and /
                sed -i "s#^DEVICESCAN\$#$SMARTD_LINE#" /etc/smartd.conf
            else
                echo "!! /etc/smartd.conf isn't the default, so it wasn't changed. Add this line yourself:"
                echo "   $SMARTD_LINE"
            fi
        fi
    else
        sed -i 's#^DEVICESCAN .*matrix-notify.*$#DEVICESCAN#' /etc/smartd.conf
    fi
    systemctl restart smartd
fi

# --- onfailure ------------------------------------------------------------------------------------

if want onfailure; then
    install -Dm644 systemd/matrix-notify-failure@.service /etc/systemd/system/matrix-notify-failure@.service
    install -Dm644 systemd/10-matrix-onfailure.conf /etc/systemd/system/service.d/10-matrix-onfailure.conf
    install -Dm644 systemd/10-no-onfailure.conf /etc/systemd/system/matrix-notify-failure@.service.d/10-no-onfailure.conf
else
    rm -f /etc/systemd/system/service.d/10-matrix-onfailure.conf /etc/systemd/system/matrix-notify-failure@.service
    rm -rf /etc/systemd/system/matrix-notify-failure@.service.d
    rmdir /etc/systemd/system/service.d 2>/dev/null || true
fi
systemctl daemon-reload

# --- smart-textfile -------------------------------------------------------------------------------

if want smart-textfile; then
    install -Dm755 smart-textfile /usr/local/bin/smart-textfile
    install -d -m755 /var/lib/node_exporter/textfile
    for unit in smart-textfile.service smart-textfile.timer; do
        install -Dm644 "systemd/$unit" "/etc/systemd/system/$unit"
    done
    systemctl daemon-reload
    systemctl enable --now smart-textfile.timer
    systemctl start smart-textfile.service
elif [ -e /etc/systemd/system/smart-textfile.timer ]; then
    systemctl disable --now smart-textfile.timer || true
    rm -f /etc/systemd/system/smart-textfile.timer /etc/systemd/system/smart-textfile.service \
          /usr/local/bin/smart-textfile /var/lib/node_exporter/textfile/smart.prom
    systemctl daemon-reload
fi

# --- ssh-guard ------------------------------------------------------------------------------------

PAM_ENABLED=false
grep -q 'ssh-guard' /etc/pam.d/sshd && PAM_ENABLED=true

if want ssh-guard; then
    install -Dm755 ssh-guard /usr/local/bin/ssh-guard
    for unit in ssh-guard-watch.service ssh-guard-watch.timer; do
        install -Dm644 "systemd/$unit" "/etc/systemd/system/$unit"
    done
    systemctl daemon-reload
    systemctl enable --now ssh-guard-watch.timer
elif $PAM_ENABLED; then
    # Removing the script while PAM still calls it would block every SSH login
    echo "!! ssh-guard is not in MODULES but is still enabled in /etc/pam.d/sshd, so it was left installed."
    echo "   Remove this line first:  sudoedit /etc/pam.d/sshd"
    echo "   $PAM_LINE"
elif [ -e /etc/systemd/system/ssh-guard-watch.timer ]; then
    systemctl disable --now ssh-guard-watch.timer || true
    rm -f /etc/systemd/system/ssh-guard-watch.timer /etc/systemd/system/ssh-guard-watch.service /usr/local/bin/ssh-guard
    nft delete table inet ssh_guard 2>/dev/null || true  # lift all bans
    systemctl daemon-reload
fi

# --- summary --------------------------------------------------------------------------------------

echo
echo "Modules:"
for m in $ALL_MODULES; do
    if want "$m"; then echo "  on   $m"; else echo "  off  $m"; fi
done
echo
[ -s /etc/sema/token ] || echo "Save the bot token:  sudo install -m600 /dev/stdin /etc/sema/token   (paste, Enter, Ctrl+D)"
grep -q '^ROOM=""' "$CONFIG" && echo "Set ROOM:            sudoedit $CONFIG"
echo "Test sending:        sudo matrix-notify -s Test 'hello'"
echo "Test urgent ping:    sudo matrix-notify -m -s 'Urgent test' 'this should ping'"

if want ssh-guard && ! $PAM_ENABLED; then
    cat <<EOF

ssh-guard is installed but not enabled. To enable it:
  1. Keep a root shell open (sudo -i) in case something goes wrong.
  2. sudoedit /etc/pam.d/sshd   and add this line right after "account include system-remote-login":
       $PAM_LINE
  3. From another device: ssh in, and approve the login in Matrix with ✅.
  To disable: remove that line. Console logins never go through it.
EOF
fi

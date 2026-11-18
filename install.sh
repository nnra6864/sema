#!/bin/sh
# Installs sema. Run as: sudo sh ~/Packages/sema/install.sh
# Safe to run again: it updates scripts and units, and never overwrites your config or token.
# Modules are turned on or off to match MODULES in /etc/sema/config.
set -eu
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "Run with sudo" >&2; exit 1; }

CONFIG=/etc/sema/config
ALL_MODULES="zed smartd onfailure smart guard scan"
DEFAULT_MODULES="zed smartd onfailure smart guard"
BIN=/usr/local/bin
UNITS=/etc/systemd/system
PAM_LINE="account   required  pam_exec.so stdout quiet $BIN/sema-guard pam"
SMARTD_LINE="DEVICESCAN -a -n standby,q -s (S/../.././02|L/../15/./03) -m <nomailer> -M exec $BIN/sema-matrix"

# --- migrate from older sema versions -------------------------------------------------------------
# Old names: matrix-notify, ssh-guard, smart-textfile, /etc/matrix-notify, /var/lib/ssh-guard, SSH_GUARD_*

if [ -d /etc/matrix-notify ] && [ ! -e /etc/sema ]; then
    mv /etc/matrix-notify /etc/sema
    sed -i 's#/etc/matrix-notify/#/etc/sema/#g' /etc/sema/config
    echo "Moved /etc/matrix-notify to /etc/sema"
fi
if [ -f "$CONFIG" ]; then
    sed -i -e 's/^SSH_GUARD_/GUARD_/' \
           -e '/^MODULES=/ s/smart-textfile/smart/; /^MODULES=/ s/ssh-guard/guard/' "$CONFIG"
fi

for timer in smart-textfile.timer ssh-guard-watch.timer; do
    [ -e "$UNITS/$timer" ] && systemctl disable --now "$timer" || true
done
rm -f "$UNITS/smart-textfile.service" "$UNITS/smart-textfile.timer" \
      "$UNITS/ssh-guard-watch.service" "$UNITS/ssh-guard-watch.timer" \
      "$UNITS/matrix-notify-failure@.service" "$UNITS/service.d/10-matrix-onfailure.conf" \
      "$BIN/matrix-notify" "$BIN/smart-textfile"
rm -rf "$UNITS/matrix-notify-failure@.service.d"
systemctl daemon-reload  # forget the removed units before anything is restarted

if [ -d /var/lib/ssh-guard ] && [ ! -e /var/lib/sema/guard ]; then
    install -d -m700 /var/lib/sema
    mv /var/lib/ssh-guard /var/lib/sema/guard
fi
nft delete table inet ssh_guard 2>/dev/null || true  # sema-guard rebuilds its bans as inet sema_guard

# The old PAM line calls $BIN/ssh-guard: keep that name working, removing it would block every SSH login
if grep -q "$BIN/ssh-guard" /etc/pam.d/sshd; then
    ln -sf sema-guard "$BIN/ssh-guard"
    echo "!! /etc/pam.d/sshd still uses the old name. Change ssh-guard to sema-guard there:  sudoedit /etc/pam.d/sshd"
else
    rm -f "$BIN/ssh-guard"
fi

# Retired: matrix-health (replaced by Prometheus + Alertmanager)
if [ -e "$UNITS/matrix-health.timer" ]; then
    systemctl disable --now matrix-health.timer || true
    rm -f "$UNITS/matrix-health.timer" "$UNITS/matrix-health.service" "$BIN/matrix-health"
    rm -rf /var/lib/matrix-health
fi

# --- core: sema, sema-matrix and the config ---------------------------------------------------

install -Dm755 sema "$BIN/sema"
install -Dm755 sema-matrix "$BIN/sema-matrix"
install -d -m700 /etc/sema
[ -f "$CONFIG" ] || install -m600 config.example "$CONFIG"

# Add settings that older configs don't have yet (never changes existing values)
add_setting() { # KEY VALUE COMMENT
    grep -q "^$1=" "$CONFIG" || printf '\n# %s\n%s=%s\n' "$3" "$1" "$2" >> "$CONFIG"
}
add_setting MENTION '"@room"' 'Who gets pinged on urgent alerts: @room, a user ID, or "" for nobody'
add_setting MODULES "\"$DEFAULT_MODULES\"" "Active modules: $ALL_MODULES (run install.sh again after changing)"
add_setting GUARD_TIMEOUT 90 'guard: seconds to answer'
add_setting GUARD_TRUST_HOURS 12 'guard: hours an approved user@IP skips approval, -1 = forever'
add_setting GUARD_BAN_HOURS -1 'guard: hours a denied IP stays banned, -1 = until lifted'
add_setting SCAN_USER '""' 'scan: user whose ~/.local/bin/phylax runs the weekly sweep (needs linger)'
add_setting SCAN_SCHEDULE '"Sun 04:00"' 'scan: when to sweep, a systemd OnCalendar value ("daily", "Mon,Thu 04:00", ...)'

# Read MODULES without executing the config
MODULES=$(sed -n 's/^MODULES=["'\'']\{0,1\}\([^"'\'']*\).*/\1/p' "$CONFIG" | tail -n1)
for m in $MODULES; do
    case " $ALL_MODULES " in *" $m "*) ;; *) echo "!! Unknown module '$m' in MODULES, ignoring it" ;; esac
done
want() { case " $MODULES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# --- zed ------------------------------------------------------------------------------------------
# ZED sends its "emails" through sema-matrix. The block is appended so it overrides the defaults above it.

ZEDRC=/etc/zfs/zed.d/zed.rc
if [ -f "$ZEDRC" ]; then
    # Remove the current block (between markers) and the block from older versions
    sed -i -e '/^# >>> sema/,/^# <<< sema/d' \
           -e '/^# Matrix alerts through matrix-notify/,/^ZED_NOTIFY_VERBOSE=1$/d' "$ZEDRC"
    if want zed; then
        cat >> "$ZEDRC" <<EOF
# >>> sema: ZFS alerts through sema-matrix (managed by sema's install.sh)
ZED_EMAIL_ADDR="matrix"
ZED_EMAIL_PROG="$BIN/sema-matrix"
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
    # Reset any line sema wrote (old or new name) back to the default, then apply the current one
    sed -i 's#^DEVICESCAN .*\(matrix-notify\|sema-matrix\).*$#DEVICESCAN#' /etc/smartd.conf
    if want smartd; then
        if grep -qx 'DEVICESCAN' /etc/smartd.conf; then
            [ -e /etc/smartd.conf.bak ] || cp /etc/smartd.conf /etc/smartd.conf.bak
            # '#' as the sed delimiter: the line itself contains | and /
            sed -i "s#^DEVICESCAN\$#$SMARTD_LINE#" /etc/smartd.conf
        else
            echo "!! /etc/smartd.conf isn't the default, so it wasn't changed. Add this line yourself:"
            echo "   $SMARTD_LINE"
        fi
    fi
    systemctl restart smartd
fi

# --- onfailure ------------------------------------------------------------------------------------

if want onfailure; then
    install -Dm644 systemd/sema-failure@.service "$UNITS/sema-failure@.service"
    install -Dm644 systemd/10-sema-onfailure.conf "$UNITS/service.d/10-sema-onfailure.conf"
    install -Dm644 systemd/10-no-onfailure.conf "$UNITS/sema-failure@.service.d/10-no-onfailure.conf"
else
    rm -f "$UNITS/service.d/10-sema-onfailure.conf" "$UNITS/sema-failure@.service"
    rm -rf "$UNITS/sema-failure@.service.d"
    rmdir "$UNITS/service.d" 2>/dev/null || true
fi
systemctl daemon-reload

# --- smart ----------------------------------------------------------------------------------------

if want smart; then
    install -Dm755 sema-smart "$BIN/sema-smart"
    install -d -m755 /var/lib/node_exporter/textfile
    for unit in sema-smart.service sema-smart.timer; do
        install -Dm644 "systemd/$unit" "$UNITS/$unit"
    done
    systemctl daemon-reload
    systemctl enable --now sema-smart.timer
    systemctl start sema-smart.service
elif [ -e "$UNITS/sema-smart.timer" ]; then
    systemctl disable --now sema-smart.timer || true
    rm -f "$UNITS/sema-smart.timer" "$UNITS/sema-smart.service" "$BIN/sema-smart" \
          /var/lib/node_exporter/textfile/smart.prom
    systemctl daemon-reload
fi

# --- guard ----------------------------------------------------------------------------------------

PAM_ENABLED=false
grep -qE "$BIN/(sema|ssh)-guard" /etc/pam.d/sshd && PAM_ENABLED=true

if want guard; then
    install -Dm755 sema-guard "$BIN/sema-guard"
    for unit in sema-guard-watch.service sema-guard-watch.timer; do
        install -Dm644 "systemd/$unit" "$UNITS/$unit"
    done
    systemctl daemon-reload
    systemctl enable --now sema-guard-watch.timer
    systemctl start sema-guard-watch.service  # restore bans right away
elif $PAM_ENABLED; then
    # Removing the script while PAM still calls it would block every SSH login, so keep it installed and current
    install -Dm755 sema-guard "$BIN/sema-guard"
    echo "!! guard is not in MODULES but is still enabled in /etc/pam.d/sshd, so it was left installed."
    echo "   Remove this line first:  sudoedit /etc/pam.d/sshd"
    echo "   $PAM_LINE"
elif [ -e "$UNITS/sema-guard-watch.timer" ]; then
    systemctl disable --now sema-guard-watch.timer || true
    rm -f "$UNITS/sema-guard-watch.timer" "$UNITS/sema-guard-watch.service" "$BIN/sema-guard"
    nft delete table inet sema_guard 2>/dev/null || true  # lift all bans
    systemctl daemon-reload
fi

# --- scan -----------------------------------------------------------------------------------------
# Weekly phylax sweep. phylax itself is installed per user (~/Packages/phylax/install.sh).

if want scan; then
    install -Dm755 sema-scan "$BIN/sema-scan"
    for unit in sema-scan.service sema-scan.timer; do
        install -Dm644 "systemd/$unit" "$UNITS/$unit"
    done
    SCAN_SCHEDULE=$(sed -n 's/^SCAN_SCHEDULE=["'\'']\{0,1\}\([^"'\'']*\).*/\1/p' "$CONFIG" | tail -n1)
    install -d "$UNITS/sema-scan.timer.d"
    printf '[Timer]\nOnCalendar=\nOnCalendar=%s\n' "${SCAN_SCHEDULE:-Sun 04:00}" > "$UNITS/sema-scan.timer.d/10-schedule.conf"
    systemd-analyze calendar "${SCAN_SCHEDULE:-Sun 04:00}" >/dev/null 2>&1 || echo "!! scan: SCAN_SCHEDULE '$SCAN_SCHEDULE' isn't a valid OnCalendar value"
    systemctl daemon-reload
    systemctl enable --now sema-scan.timer
    systemctl restart sema-scan.timer  # pick up a changed schedule
    SCAN_USER=$(sed -n 's/^SCAN_USER=["'\'']\{0,1\}\([^"'\'']*\).*/\1/p' "$CONFIG" | tail -n1)
    if [ -z "$SCAN_USER" ]; then
        echo "!! scan: set SCAN_USER in $CONFIG"
    elif [ ! -x "$(getent passwd "$SCAN_USER" | cut -d: -f6)/.local/bin/phylax" ]; then
        echo "!! scan: phylax isn't installed for $SCAN_USER. As $SCAN_USER run: sh ~/Packages/phylax/install.sh"
    fi
elif [ -e "$UNITS/sema-scan.timer" ]; then
    systemctl disable --now sema-scan.timer || true
    rm -f "$UNITS/sema-scan.timer" "$UNITS/sema-scan.service" "$BIN/sema-scan"
    rm -rf "$UNITS/sema-scan.timer.d"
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
echo "Test sending:        sudo sema matrix -s Test 'hello'"
echo "Test urgent ping:    sudo sema matrix -m -s 'Urgent test' 'this should ping'"

if want guard && ! $PAM_ENABLED; then
    cat <<EOF

guard is installed but not enabled. To enable it:
  1. Keep a root shell open (sudo -i) in case something goes wrong.
  2. sudoedit /etc/pam.d/sshd   and add this line right after "account include system-remote-login":
       $PAM_LINE
  3. From another device: ssh in, and approve the login in Matrix with ✅.
  To disable: remove that line. Console logins never go through it.
EOF
fi

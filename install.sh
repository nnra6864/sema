#!/bin/sh
# Installs the host side of alerting. Run as: sudo sh ~/Containers/sema/install.sh
# Safe to run again: it updates scripts and units, and never overwrites your config or token.
#
# Installs:
#   matrix-notify     ZED, smartd and failed systemd services → Matrix (works even if the Monitor stack is down)
#   smart-textfile    SMART metrics for Prometheus (node_exporter textfile collector)
#   ssh-guard         Matrix approval for SSH logins. Installed but NOT enabled; see the end of this script
#
# Metrics-based alerts (disk space, containers, failed units, ...) live in ~/Containers/Monitor
# (Prometheus + Alertmanager + matrix-receiver).
set -eu
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "Run with sudo" >&2; exit 1; }

# Scripts, config, token directory
install -Dm755 matrix-notify /usr/local/bin/matrix-notify
install -Dm755 smart-textfile /usr/local/bin/smart-textfile
install -Dm755 ssh-guard /usr/local/bin/ssh-guard
install -d -m700 /etc/matrix-notify
[ -f /etc/matrix-notify/config ] || install -m600 config.example /etc/matrix-notify/config
grep -q '^MENTION=' /etc/matrix-notify/config || cat >> /etc/matrix-notify/config <<'EOF'

# Who gets @mentioned on urgent alerts and SSH approvals
MENTION="@nnra6864:nnstdios.com"
# SSH approval: seconds to react, and how long an approved user@IP stays trusted
SSH_GUARD_TIMEOUT=90
SSH_GUARD_TRUST_HOURS=12
EOF

# Retired: matrix-health (replaced by Prometheus + Alertmanager)
if [ -e /etc/systemd/system/matrix-health.timer ]; then
    systemctl disable --now matrix-health.timer || true
    rm -f /etc/systemd/system/matrix-health.timer /etc/systemd/system/matrix-health.service /usr/local/bin/matrix-health
    rm -rf /var/lib/matrix-health
fi

# systemd: alert on any failed system service
install -Dm644 systemd/matrix-notify-failure@.service /etc/systemd/system/matrix-notify-failure@.service
install -Dm644 systemd/10-matrix-onfailure.conf /etc/systemd/system/service.d/10-matrix-onfailure.conf
install -Dm644 systemd/10-no-onfailure.conf /etc/systemd/system/matrix-notify-failure@.service.d/10-no-onfailure.conf

# SMART metrics for node_exporter, plus the ssh-guard timer (restores bans at boot, unbans via Matrix)
install -d -m755 /var/lib/node_exporter/textfile
for unit in smart-textfile.service smart-textfile.timer ssh-guard-watch.service ssh-guard-watch.timer; do
    install -Dm644 "systemd/$unit" "/etc/systemd/system/$unit"
done
systemctl daemon-reload
systemctl enable --now smart-textfile.timer ssh-guard-watch.timer
systemctl start smart-textfile.service

# ZED: send its "emails" through matrix-notify. Appended settings override the ones above them.
if ! grep -q 'matrix-notify' /etc/zfs/zed.d/zed.rc; then
    cat >> /etc/zfs/zed.d/zed.rc <<'EOF'

# Matrix alerts through matrix-notify (added by ~/Containers/sema/install.sh)
ZED_EMAIL_ADDR="matrix"
ZED_EMAIL_PROG="/usr/local/bin/matrix-notify"
ZED_EMAIL_OPTS="-s '@SUBJECT@'"
# Also report successful scrubs and resilvers, not just problems
ZED_NOTIFY_VERBOSE=1
EOF
fi
systemctl restart zfs-zed

# smartd: disk health warnings go to matrix-notify instead of root's mailbox.
# Short self-test daily at 02:00, long self-test on the 15th at 03:00 (away from the monthly scrub).
# -n standby,q leaves sleeping disks alone.
SMARTD_LINE='DEVICESCAN -a -n standby,q -s (S/../.././02|L/../15/./03) -m <nomailer> -M exec /usr/local/bin/matrix-notify'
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
systemctl restart smartd

echo
echo "Installed. Checks:"
[ -s /etc/matrix-notify/token ] || echo "  - Save the bot token:  sudo install -m600 /dev/stdin /etc/matrix-notify/token   (paste, Enter, Ctrl+D)"
echo "  - Test sending:        sudo matrix-notify -s Test 'hello'"
echo "  - Test urgent ping:    sudo matrix-notify -m -s 'Urgent test' 'this should ring your phone'"
echo "  - SMART metrics:       cat /var/lib/node_exporter/textfile/smart.prom"
echo
if grep -q 'ssh-guard' /etc/pam.d/sshd; then
    echo "ssh-guard is ENABLED in /etc/pam.d/sshd."
else
    cat <<'EOF'
ssh-guard is installed but NOT enabled. To enable it:
  1. Keep a root shell open (sudo -i) in case something goes wrong.
  2. sudoedit /etc/pam.d/sshd   and add this line right after "account include system-remote-login":
       account   required  pam_exec.so stdout quiet /usr/local/bin/ssh-guard pam
  3. From another device: ssh in, and approve the login in Matrix with ✅.
  To disable: remove that line. Console logins never go through it.
EOF
fi

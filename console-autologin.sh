#!/usr/bin/env bash
set -euo pipefail

# Configure the container console to auto-login as root.
# In LXC there are two getty paths:
#   container-getty@1.service -> /dev/tty1 (Proxmox web noVNC console)
#   console-getty.service     -> /dev/console (pct console / serial)

agetty_opts="--autologin root --noissue --keep-baud"

if [[ -f /usr/lib/systemd/system/container-getty@.service ]]; then
  mkdir -p /etc/systemd/system/container-getty@.service.d
  cat > /etc/systemd/system/container-getty@.service.d/override.conf <<EOF
[Service]
Environment=TERM=linux
ExecStart=
ExecStart=-/sbin/agetty ${agetty_opts} - 115200,38400,9600 linux
EOF
fi

if [[ -f /usr/lib/systemd/system/console-getty.service ]]; then
  console_port="-"
  console_stdio=""
  if grep -qs '^StandardInput=null' /run/systemd/system/console-getty.service.d/override.conf; then
    console_port="console"
    console_stdio=$'StandardInput=null\nStandardOutput=null'
  fi
  mkdir -p /etc/systemd/system/console-getty.service.d
  cat > /etc/systemd/system/console-getty.service.d/override.conf <<EOF
[Service]
Environment=TERM=linux
ExecStart=
ExecStart=-/sbin/agetty ${agetty_opts} 115200,38400,9600 ${console_port} linux
${console_stdio}
EOF
  systemctl enable console-getty.service >/dev/null 2>&1 || true
fi

mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty ${agetty_opts} %I \$TERM
EOF

systemctl daemon-reload
for tty in $(tr '\0' '\n' < /proc/1/environ 2>/dev/null | sed -n 's/^container_ttys=//p'); do
  systemctl restart "container-getty@${tty#pts/}.service" >/dev/null 2>&1 || true
done
systemctl restart getty@tty1.service >/dev/null 2>&1 || true
if systemctl is-active --quiet console-getty.service; then
  systemctl restart console-getty.service >/dev/null 2>&1 || true
fi

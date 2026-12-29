#!/usr/bin/env bash
set -euo pipefail

# StreamStash Proxmox VE LXC installer.
# Run as root on the Proxmox VE host:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/Mirvion/streamstash-lxc/main/streamstash.sh)"

REPO_RAW="${REPO_RAW:-https://raw.githubusercontent.com/Mirvion/streamstash-lxc/main}"
CTID="${CTID:-}"
CT_HOSTNAME="${CT_HOSTNAME:-streamstash}"
CORES="${CORES:-2}"
RAM="${RAM:-2048}"
SWAP="${SWAP:-512}"
DISK_SIZE="${DISK_SIZE:-32}"
PORT="${PORT:-18322}"
BRIDGE="${BRIDGE:-vmbr0}"
STORAGE="${STORAGE:-}"
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-}"
TEMPLATE="${TEMPLATE:-}"

fail() {
  echo "Error: $*" >&2
  exit 1
}

if [[ "${EUID}" -ne 0 ]]; then
  fail "run this script as root on the Proxmox VE host."
fi

command -v pct >/dev/null 2>&1 || fail "Proxmox VE tools (pct) not found."
command -v pvesh >/dev/null 2>&1 || fail "Proxmox VE tools (pvesh) not found."
command -v pveam >/dev/null 2>&1 || fail "Proxmox VE tools (pveam) not found."
command -v pvesm >/dev/null 2>&1 || fail "Proxmox VE tools (pvesm) not found."

if [[ -z "$CTID" ]]; then
  CTID="$(pvesh get /cluster/nextid | tr -d '"[:space:]')"
fi
[[ "$CTID" =~ ^[0-9]+$ ]] || fail "CTID must be a numeric container id."

if ! [[ "$PORT" =~ ^[0-9]+$ ]] || (( 10#$PORT < 1 || 10#$PORT > 65535 )); then
  fail "PORT must be a number between 1 and 65535."
fi
PORT="$((10#$PORT))"

if pct status "$CTID" >/dev/null 2>&1; then
  fail "container $CTID already exists; set CTID to a free id."
fi

if [[ -z "$STORAGE" ]]; then
  STORAGE="$(pvesm status -content rootdir | awk 'NR > 1 && $3 == "active" { print $1; exit }')"
fi
[[ -n "$STORAGE" ]] || fail "no active rootdir storage found; set STORAGE."

if [[ -z "$TEMPLATE_STORAGE" ]]; then
  TEMPLATE_STORAGE="$(pvesm status -content vztmpl | awk 'NR > 1 && $3 == "active" { print $1; exit }')"
fi
[[ -n "$TEMPLATE_STORAGE" ]] || fail "no active vztmpl storage found; set TEMPLATE_STORAGE."

if [[ -z "$TEMPLATE" ]]; then
  TEMPLATE="$(pveam available --section system \
    | awk '{ print $2 }' \
    | grep -E '^debian-(12|13)-standard_.*_amd64\.tar\.zst$' \
    | sort -V \
    | tail -n 1 || true)"
fi
[[ -n "$TEMPLATE" ]] || fail "no Debian template found; set TEMPLATE."

if ! pveam list "$TEMPLATE_STORAGE" | grep -Fq "$TEMPLATE"; then
  echo "Downloading template $TEMPLATE to $TEMPLATE_STORAGE..."
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE"
fi

echo "Creating container $CTID ($CT_HOSTNAME)..."
pct create "$CTID" "${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE}" \
  --hostname "$CT_HOSTNAME" \
  --cores "$CORES" \
  --memory "$RAM" \
  --swap "$SWAP" \
  --rootfs "${STORAGE}:${DISK_SIZE}" \
  --net0 "name=eth0,bridge=${BRIDGE},ip=dhcp,type=veth" \
  --features "nesting=1,keyctl=1" \
  --unprivileged 1 \
  --onboot 1 \
  --ostype debian \
  --description "StreamStash"

echo "Starting container $CTID..."
pct start "$CTID"

network_ready=0
for _ in $(seq 1 30); do
  if pct exec "$CTID" -- sh -c 'ip route | grep -q "^default"' >/dev/null 2>&1; then
    network_ready=1
    break
  fi
  sleep 2
done
[[ "$network_ready" -eq 1 ]] || fail "container network did not come up."

setup_script="$(mktemp)"
update_script="$(mktemp)"
trap 'rm -f "$setup_script" "$update_script"' EXIT

cat > "$setup_script" <<'SETUP'
#!/usr/bin/env bash
set -euo pipefail

port="$1"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl gnupg

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

. /etc/os-release
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian ${VERSION_CODENAME} stable" > /etc/apt/sources.list.d/docker.list

apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
systemctl enable --now docker

mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --noclear %I $TERM
EOF
systemctl daemon-reload
systemctl restart getty@tty1

mkdir -p /opt/streamstash
cat > /opt/streamstash/docker-compose.yml <<COMPOSE
services:
  streamstash:
    image: ghcr.io/mirvion/streamstash:latest
    restart: unless-stopped
    ports:
      - "${port}:18322"
    volumes:
      - streamstash-data:/data

volumes:
  streamstash-data:
COMPOSE

docker compose -f /opt/streamstash/docker-compose.yml pull
docker compose -f /opt/streamstash/docker-compose.yml up -d
SETUP

curl -fsSL "${REPO_RAW}/update.sh" -o "$update_script"

pct push "$CTID" "$setup_script" /tmp/streamstash-setup.sh --perms 0755
pct push "$CTID" "$update_script" /usr/local/bin/streamstash-update --perms 0755
pct exec "$CTID" -- ln -sf /usr/local/bin/streamstash-update /usr/local/bin/update
pct exec "$CTID" -- /tmp/streamstash-setup.sh "$PORT"
pct exec "$CTID" -- rm -f /tmp/streamstash-setup.sh

ip_address="$(pct exec "$CTID" -- hostname -I | awk '{ print $1 }')"

echo
echo "StreamStash is installed in container $CTID."
echo "Open: http://${ip_address}:${PORT}"
echo "Update from the Proxmox host: pct exec $CTID -- update"
echo "Or inside the container:       update"

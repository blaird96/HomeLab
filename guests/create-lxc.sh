#!/usr/bin/env bash
# create-lxc.sh — creates the two containers from inventory.yaml on pve01.
#   110 apps     LAB  (VLAN 30)  10.10.30.10  Docker host for self-hosted apps
#   111 monitor  MGMT (untagged) 10.10.10.11  Uptime Kuma
# Run as root on pve01: bash create-lxc.sh
# pve01 was installed on ext4/LVM. Set STORAGE=local-zfs on a ZFS install.
set -euo pipefail

STORAGE="${STORAGE:-local-lvm}"
DOMAIN="home.arpa"
SSH_KEYS="${SSH_KEYS:-/root/.ssh/authorized_keys}"   # your public key(s); see runbook Stage 3

[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
[[ -s "$SSH_KEYS" ]] || { echo "Put your SSH public key in $SSH_KEYS first." >&2; exit 1; }

echo "== Fetching the newest Debian 13 template"
pveam update >/dev/null
TEMPLATE="$(pveam available --section system | awk '/debian-13-standard_.*_amd64/ {print $2}' | sort -V | tail -1)"
[[ -n "$TEMPLATE" ]] || { echo "No debian-13-standard template found." >&2; exit 1; }
pveam list local | grep -q "$TEMPLATE" || pveam download local "$TEMPLATE"

create_ct() {
  local id="$1" name="$2" cores="$3" mem="$4" disk="$5" net="$6" ns="$7"
  if pct status "$id" >/dev/null 2>&1; then
    echo "CT $id ($name) already exists, skipping create"
    return 0
  fi
  pct create "$id" "local:vztmpl/$TEMPLATE" \
    --hostname "$name" \
    --cores "$cores" --memory "$mem" --swap 512 \
    --rootfs "$STORAGE:$disk" \
    --net0 "$net" \
    --nameserver "$ns" --searchdomain "$DOMAIN" \
    --unprivileged 1 --features nesting=1,keyctl=1 \
    --ssh-public-keys "$SSH_KEYS" \
    --timezone host \
    --onboot 1 --start 1
  echo "Created CT $id ($name)"
}

install_docker() {
  local id="$1"
  pct exec "$id" -- bash -c '
    set -e
    command -v docker >/dev/null && exit 0
    apt-get update
    apt-get install -y ca-certificates curl
    curl -fsSL https://get.docker.com | sh
    systemctl enable --now docker'
}

echo "== CT 110 apps (LAB)"
create_ct 110 apps 2 6144 100 \
  "name=eth0,bridge=vmbr0,tag=30,ip=10.10.30.10/24,gw=10.10.30.1" 10.10.30.1
sleep 5
install_docker 110

echo "== CT 111 monitor (MGMT)"
create_ct 111 monitor 1 2048 16 \
  "name=eth0,bridge=vmbr0,ip=10.10.10.11/24,gw=10.10.10.1" 10.10.10.1
sleep 5
install_docker 111
pct exec 111 -- bash -c '
  docker ps -a --format "{{.Names}}" | grep -qx uptime-kuma || \
  docker run -d --name uptime-kuma --restart=unless-stopped \
    -p 3001:3001 -v uptime-kuma:/app/data louislam/uptime-kuma:2'

echo
echo "Done."
echo "  Uptime Kuma: http://10.10.10.11:3001  (create the admin account on first visit)"
echo "  Apps host:   ssh root@10.10.30.10"

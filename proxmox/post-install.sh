#!/usr/bin/env bash
# post-install.sh — first-boot setup for pve01 (Proxmox VE 9.x on Debian 13 "trixie").
# Safe to re-run. Run as root on the host: bash post-install.sh
#
# What it does:
#   1. Disables the enterprise repos (they need a paid subscription).
#   2. Adds the free pve-no-subscription repo (deb822 .sources format).
#   3. Updates the system.
#   4. Caps the ZFS memory cache (ARC) at 4 GiB so guests keep their RAM.
#   5. Lets the "local" storage hold cloud-init snippets.
#   6. Sets the timezone.
set -euo pipefail

SRC_DIR=/etc/apt/sources.list.d
ARC_MAX_BYTES=$((4 * 1024 * 1024 * 1024))
TZ_NAME="America/New_York"

[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }

disable_source() {
  local f="$1"
  [[ -f "$f" ]] || return 0
  if grep -q '^Enabled:' "$f"; then
    sed -i 's/^Enabled:.*/Enabled: false/' "$f"
  else
    printf 'Enabled: false\n' >> "$f"
  fi
  echo "Disabled $f"
}

echo "== 1. Disable enterprise repositories"
disable_source "$SRC_DIR/pve-enterprise.sources"
disable_source "$SRC_DIR/ceph.sources"   # ships pointing at the enterprise Ceph repo; no Ceph here

echo "== 2. Add pve-no-subscription"
cat > "$SRC_DIR/proxmox.sources" <<'EOF'
Types: deb
URIs: http://download.proxmox.com/debian/pve
Suites: trixie
Components: pve-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF

echo "== 3. Update"
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get -y full-upgrade

echo "== 4. ZFS ARC cap"
if zfs list >/dev/null 2>&1; then
  echo "options zfs zfs_arc_max=${ARC_MAX_BYTES}" > /etc/modprobe.d/zfs.conf
  echo "${ARC_MAX_BYTES}" > /sys/module/zfs/parameters/zfs_arc_max || true
  update-initramfs -u -k all
  echo "ARC capped at 4 GiB"
else
  echo "No ZFS pool found, skipping"
fi

echo "== 5. Allow snippets on local storage"
pvesm set local --content iso,vztmpl,backup,snippets
mkdir -p /var/lib/vz/snippets

echo "== 6. Timezone"
timedatectl set-timezone "$TZ_NAME"

echo
echo "Done. Reboot when convenient: reboot"
echo "Then in the web UI: Datacenter > Permissions > Two Factor, add TOTP for root@pam."

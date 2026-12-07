#!/usr/bin/env bash
# create-vm.sh — builds VM 200 "agenthub" on pve01 from the Ubuntu 24.04 cloud image.
#   AGENTS network (VLAN 40), 10.10.40.10, 4 vCPU, 8 GB RAM, 80 GB disk.
# Run as root on pve01, from this folder: bash create-vm.sh
# Before running: put your SSH public key into user-data.yaml (replace the placeholder).
set -euo pipefail

VMID=200
NAME=agenthub
STORAGE="${STORAGE:-local-lvm}"
IMG_URL="https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
IMG="/var/lib/vz/template/noble-server-cloudimg-amd64.img"
SNIPPET="/var/lib/vz/snippets/agenthub-user-data.yaml"
HERE="$(cd "$(dirname "$0")" && pwd)"

[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
if grep -q 'REPLACE_WITH_YOUR_PUBLIC_KEY' "$HERE/user-data.yaml"; then
  echo "Edit user-data.yaml and paste your SSH public key first." >&2; exit 1
fi
if qm status "$VMID" >/dev/null 2>&1; then
  echo "VM $VMID already exists. Delete it first if you want to rebuild." >&2; exit 1
fi

echo "== Downloading Ubuntu 24.04 cloud image"
mkdir -p "$(dirname "$IMG")"
wget -q --show-progress -O "$IMG" "$IMG_URL"

echo "== Installing cloud-init user data"
mkdir -p "$(dirname "$SNIPPET")"
cp "$HERE/user-data.yaml" "$SNIPPET"

echo "== Creating VM $VMID"
qm create "$VMID" --name "$NAME" \
  --memory 8192 --cores 4 --cpu host \
  --net0 virtio,bridge=vmbr0,tag=40 \
  --scsihw virtio-scsi-single \
  --agent enabled=1 --ostype l26 \
  --serial0 socket --vga serial0
qm set "$VMID" --scsi0 "${STORAGE}:0,import-from=${IMG},discard=on,ssd=1"
qm disk resize "$VMID" scsi0 80G
qm set "$VMID" --ide2 "${STORAGE}:cloudinit" --boot order=scsi0
qm set "$VMID" --ipconfig0 ip=10.10.40.10/24,gw=10.10.40.1 \
  --nameserver 10.10.40.1 --searchdomain home.arpa
qm set "$VMID" --cicustom "user=local:snippets/agenthub-user-data.yaml"
qm set "$VMID" --onboot 1

echo "== Starting"
qm start "$VMID"
echo
echo "Give it 2-3 minutes for first boot, then from your laptop (the key in user-data.yaml):"
echo "  scp guests/agenthub/bootstrap.sh brendan@10.10.40.10:~/"
echo "  ssh brendan@10.10.40.10 'bash ~/bootstrap.sh'"
echo "Then snapshot it:  qm snapshot $VMID clean --description 'fresh install + CLIs'"

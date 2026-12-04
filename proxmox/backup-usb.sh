#!/usr/bin/env bash
# backup-usb.sh — prepares a USB drive as nightly backup storage on pve01.
# WARNING: formats the drive you name. Run as root: bash backup-usb.sh /dev/sdX
set -euo pipefail

DEV="${1:-}"
MNT=/mnt/usb-backup
[[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }
[[ -b "$DEV" ]] || { echo "Usage: $0 /dev/sdX   (find it with: lsblk -o NAME,SIZE,MODEL,TRAN)" >&2; exit 1; }

lsblk -o NAME,SIZE,MODEL,TRAN "$DEV"
read -r -p "ERASE everything on $DEV? Type YES to continue: " ok
[[ "$ok" == "YES" ]] || { echo "Aborted."; exit 1; }

wipefs -a "$DEV"
parted -s "$DEV" mklabel gpt mkpart backup ext4 0% 100%
sleep 2
PART="$(lsblk -lnpo NAME "$DEV" | sed -n 2p)"
mkfs.ext4 -F -L pve-backup "$PART"
UUID="$(blkid -s UUID -o value "$PART")"

mkdir -p "$MNT"
grep -q "$UUID" /etc/fstab || echo "UUID=$UUID $MNT ext4 defaults,nofail,x-systemd.device-timeout=10 0 2" >> /etc/fstab
systemctl daemon-reload
mount "$MNT"

pvesm status | grep -q '^usb-backup' || \
  pvesm add dir usb-backup --path "$MNT" --content backup --is_mountpoint 1

echo
echo "Storage 'usb-backup' ready. Now schedule the job in the web UI:"
echo "  Datacenter > Backup > Add: Storage usb-backup, Schedule 02:00, All guests,"
echo "  Mode Snapshot, Retention: keep-last 7, keep-weekly 4."

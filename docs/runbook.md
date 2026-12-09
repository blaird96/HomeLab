# Homelab Setup Runbook

Phase 1: OPNsense firewall, managed switch, Proxmox host, three guests.
Addresses and names come from [`inventory.yaml`](../inventory.yaml); change them there first.

## Overview

Build order: **prep → firewall → switch → Proxmox → guests → cutover → validate.**
The whole new network is built and tested *behind* the Verizon router first
(OPNsense's WAN plugs into a Verizon LAN port), so the house stays online until
a single, reversible cutover at the end.

| Stage | What | Where | Needs the rack? |
|---|---|---|---|
| 0 | Downloads, USB installers, label drops | Your PC | No |
| 1 | OPNsense | Beelink Mini S13 | No (desk) |
| 2 | VLANs | TL-SG116E | No (desk) |
| 3 | Proxmox VE | M920q | No (desk) |
| 4 | Containers + AgentHub VM | pve01 | No |
| 5 | Cutover, Wi-Fi AP, WireGuard | Utility room | Yes |
| 6 | Validation | Everywhere | Yes |

Stages 0–4 can all happen on a desk before the rack arrives.

Conventions: commands starting `#` run as root, `$` as your user. `CHANGE_ME`
marks a secret you choose; keep real secrets in a password manager, never in git.

## Network plan

| Network | Switch VLAN | Subnet | Gateway | DHCP pool | Who lives here |
|---|---|---|---|---|---|
| MGMT | 1 (untagged) | 10.10.10.0/24 | .1 | .100–.199 | fw01, sw01, pve01, monitor, admin port |
| TRUSTED | 20 | 10.10.20.0/24 | .1 | .100–.199 | Wall drops, Wi-Fi |
| LAB | 30 | 10.10.30.0/24 | .1 | .100–.199 | apps container |
| AGENTS | 40 | 10.10.40.0/24 | .1 | .100–.199 | agenthub VM |
| IOT | 50 | 10.10.50.0/24 | .1 | .100–.199 | Wired smart devices |
| WIREGUARD | — | 10.10.99.0/24 | .1 | — | Phone, laptop remotely |

Why MGMT is untagged: TP-Link Easy Smart switches keep their own web UI on
VLAN 1, and it can't be moved. Carrying MGMT untagged on VLAN 1 makes the
switch reachable at 10.10.10.2 with no tricks.

**Known limitation:** an Easy Smart switch answers its web UI on *any* port to
anyone who sets an address in its subnet. Give it a long password; replace it
with a fully managed switch in Phase 2 if that matters.

| Host | IP | DNS name |
|---|---|---|
| fw01 (OPNsense) | 10.10.10.1 (and .1 on every network) | fw01.home.arpa |
| sw01 (TL-SG116E) | 10.10.10.2 | sw01.home.arpa |
| pve01 (Proxmox) | 10.10.10.10 | pve01.home.arpa |
| monitor (LXC 111) | 10.10.10.11 | monitor.home.arpa |
| ap01 (Verizon router as AP) | 10.10.20.2 | ap01.home.arpa |
| apps (LXC 110) | 10.10.30.10 | apps.home.arpa |
| agenthub (VM 200) | 10.10.40.10 | agenthub.home.arpa |

**Switch ports** (U = untagged member with matching PVID, T = tagged):

| Port | Connects to | VLAN 1 | 20 | 30 | 40 | 50 | PVID |
|---|---|---|---|---|---|---|---|
| 1 | fw01 LAN (igc1) | U | T | T | T | T | 1 |
| 2 | pve01 | U | T | T | T | T | 1 |
| 3–8 | Wall drops D1–D6 | — | U | — | — | — | 20 |
| 9–12 | Spare | — | U | — | — | — | 20 |
| 13–14 | Spare (IoT) | — | — | — | — | U | 50 |
| 15 | Spare (Lab) | — | — | U | — | — | 30 |
| 16 | Admin laptop | U | — | — | — | — | 1 |

The Verizon router as AP has no VLAN-tagged SSIDs, so all Wi-Fi lands on
TRUSTED. IoT is wired-only until a VLAN-aware access point arrives in Phase 2.

## Stage 0 — Prep

1. **Download** (current as of Dec 2026):
   - Proxmox VE 9.2 ISO — <https://www.proxmox.com/en/downloads>
   - OPNsense 26.7 **vga** image (`OPNsense-26.7-vga-amd64.img.bz2`) — <https://opnsense.org/download/>
   - Ubuntu 24.04 cloud image — downloaded later by `create-vm.sh`, nothing to do now.
2. **Verify checksums** before writing anything:
   ```bash
   sha256sum proxmox-ve_9.2-*.iso          # compare with the value on the download page
   sha256sum OPNsense-26.7-vga-amd64.img.bz2
   bunzip2 OPNsense-26.7-vga-amd64.img.bz2  # writes the .img
   ```
   On Windows: `Get-FileHash .\file -Algorithm SHA256`.
3. **Write two USB sticks** with balenaEtcher or Rufus (DD mode): one Proxmox, one OPNsense.
4. **SSH key:** if you don't have one, `ssh-keygen -t ed25519` on your laptop.
   Paste the `.pub` contents into `guests/agenthub/user-data.yaml`.
5. **Label the drops:** with the Verizon router still running, unplug one basement
   cable at a time, see which room loses its connection, tag both ends D1–D6.
6. **Spare USB drive** for Proxmox backups (500 GB+).

## Stage 1 — OPNsense on the Mini S13

Staging setup: S13 **port 1 (WAN)** → a Verizon router LAN port. S13 **port 2 (LAN)**
→ switch port 1 (or straight to your laptop for now). Monitor + keyboard on the S13.

1. **Boot the USB:** power on, tap the boot-menu key (usually F7 on Beelink;
   Del for BIOS), pick the USB stick. The S13's Windows 11 gets overwritten.
2. **Install:** log in as `installer` / `opnsense`. Choose ZFS, stripe, the NVMe.
   Set a strong root password. Reboot and pull the USB.
3. **Assign interfaces** (console option 1): WAN = `igc0`, LAN = `igc1`.
   Identify ports by plugging a cable in and watching which one shows link.
   (Realtek NICs show as `re0/re1`; same steps.)
4. **LAN address** (console option 2): `10.10.10.1/24`, enable DHCP on LAN
   when asked, range `10.10.10.100`–`10.10.10.199`.
5. **Web UI:** laptop on LAN gets an address; browse to `https://10.10.10.1`.
   Run the wizard: hostname `fw01`, domain `home.arpa`, timezone America/New_York,
   WAN = DHCP. Keep "Block private networks" **off on WAN during staging**
   (WAN is on the Verizon LAN); turn it back on after cutover.
6. **Update:** System → Firmware → Status → Check for updates. Reboot if asked.
7. **VLANs:** Interfaces → Devices → VLAN (older menus: Interfaces → Other Types → VLAN).
   Create on parent `igc1`: tags 20, 30, 40, 50.
8. **Assign and enable** each VLAN (Interfaces → Assignments): name them
   TRUSTED, LAB, AGENTS, IOT. Static IPv4 `10.10.<tag>.1/24`.
9. **DHCP (Dnsmasq, the default on new installs):** Services → Dnsmasq DNS & DHCP.
   - General: set **Listen port 53053** so Unbound stays the DNS server.
     Enable *Register DHCP leases*, domain `home.arpa`.
   - DHCP ranges: one per interface, `.100`–`.199`.
   - Hosts (static leases): fw01 is static already; add `pve01 10.10.10.10`,
     `sw01 10.10.10.2`, `ap01 10.10.20.2` by MAC once you know them.
10. **DNS (Unbound):** Services → Unbound DNS → General: enable, listen on all
    interfaces. Query Forwarding: domain `home.arpa` → `127.0.0.1` port `53053`
    (so DHCP-registered names resolve). Blocklist: enable a list or two
    (e.g. a "basic" ads/malware list) for network-wide blocking.
11. **Aliases** (Firewall → Aliases):
    - `PRIVATE_NETS` (Network): `10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16`
12. **Firewall rules** — per interface, top to bottom, first match wins:

    | Interface | # | Action | Source | Destination | Port | Why |
    |---|---|---|---|---|---|---|
    | MGMT | 1 | Pass | MGMT net | any | any | Admin network |
    | TRUSTED | 1 | Pass | TRUSTED net | any | any | Your devices reach everything |
    | LAB | 1 | Pass | LAB net | LAB address | 53 TCP/UDP | DNS |
    | LAB | 2 | Block | LAB net | PRIVATE_NETS | any | No lateral moves |
    | LAB | 3 | Pass | LAB net | any | any | Internet |
    | AGENTS | 1 | Pass | AGENTS net | AGENTS address | 53 TCP/UDP | DNS |
    | AGENTS | 2 | Block | AGENTS net | PRIVATE_NETS | any | Agents stay isolated |
    | AGENTS | 3 | Pass | AGENTS net | any | any | Internet (CLIs, packages) |
    | IOT | 1 | Pass | IOT net | IOT address | 53, 123 | DNS, time |
    | IOT | 2 | Block | IOT net | PRIVATE_NETS | any | No lateral moves |
    | IOT | 3 | Pass | IOT net | any | any | Internet |

    Rule 2 on LAB/AGENTS/IOT also blocks the firewall's own web UI on those
    networks, because the firewall's addresses are private. Replies to
    connections *you* start from TRUSTED or MGMT still work (stateful).
    To let agents reach one app later, add a Pass rule above rule 2 for that
    exact host and port.
13. **Backup:** System → Configuration → Backups → Download. Store it in your
    password manager. Repeat after every major change.

## Stage 2 — TL-SG116E switch

1. **Find it:** factory IP is `192.168.0.1`. Set your laptop to `192.168.0.10/24`,
   plug into any port, browse to `http://192.168.0.1`, log in `admin`/`admin`,
   set a long new password.
2. **Firmware:** System → System Info shows the version; update from the
   TP-Link support page for your hardware version if a newer one exists.
3. **IP:** System → IP Setting → static `10.10.10.2/24`, gateway `10.10.10.1`.
   Move your laptop to port 16 and back to DHCP (it gets a MGMT address from fw01).
4. **Enable 802.1Q:** VLAN → 802.1Q VLAN → Enable.
5. **Create VLANs** following the port table above (VLAN 20, 30, 40, 50; tagged
   on ports 1–2; untagged on the access ports). In VLAN 1, set ports 3–15 to
   *Not Member*.
6. **PVIDs:** VLAN → 802.1Q PVID Setting → match the table (1 on ports 1, 2, 16;
   20 on 3–12; 50 on 13–14; 30 on 15). A port's PVID must equal its untagged VLAN.
7. **Save:** System → System Tools → Backup the config file.
8. **Test:** a laptop on port 3 should get a `10.10.20.x` address; on port 16 a
   `10.10.10.x` address. Port Mirroring and Cable Diagnostics live under Monitoring.

## Stage 3 — Proxmox VE on the M920q

1. **BIOS** (F1 at power-on): update if Lenovo has newer firmware; enable
   VT-x and VT-d; set *After Power Loss* → Power On.
2. **Install** from USB (F12 boot menu): target the NVMe, filesystem
   **ZFS (RAID0)** (single disk is fine; gives snapshots and compression).
   Country/timezone US/America/New_York. Network: hostname `pve01.home.arpa`,
   IP `10.10.10.10/24`, gateway `10.10.10.1`, DNS `10.10.10.1`. Cable on switch port 2.
3. **First login:** `https://10.10.10.10:8006`, user `root`, realm PAM.
4. **Post-install script** (from the repo):
   ```bash
   # scp -r HomeLab root@10.10.10.10:/root/   (from your laptop)
   # bash /root/HomeLab/proxmox/post-install.sh
   # reboot
   ```
   Disables the paid repos, enables the free one, updates, caps ZFS ARC at 4 GiB,
   enables cloud-init snippets, sets the timezone.
5. **VLAN-aware bridge:** compare `/etc/network/interfaces` with
   `proxmox/interfaces`. Confirm the NIC name (`ip link`), copy the file in, and
   run `ifreload -a` **from the local console**, not over SSH.
6. **Two-factor:** Datacenter → Permissions → Two Factor → Add TOTP for root@pam.
7. **UPS shutdown:** follow `proxmox/nut/README.md` (USB cable from the UPS into
   the M920q; OPNsense becomes a NUT client).
8. **Backups:** plug in the spare USB drive, `lsblk` to find it, then
   `bash proxmox/backup-usb.sh /dev/sdX`. Schedule the nightly job as the script prints.

## Stage 4 — Guests

1. **SSH key for containers:** copy your laptop's public key to pve01:
   `ssh-copy-id root@10.10.10.10` (it lands in `/root/.ssh/authorized_keys`).
2. **Containers:** `# bash /root/HomeLab/guests/create-lxc.sh`
   - CT 110 **apps** (LAB, 10.10.30.10): Debian 13 + Docker.
   - CT 111 **monitor** (MGMT, 10.10.10.11): Uptime Kuma on port 3001.
3. **AgentHub VM:** with your key pasted into `user-data.yaml`:
   `# bash /root/HomeLab/guests/agenthub/create-vm.sh`
   - Ubuntu 24.04 cloud image, VLAN 40, 10.10.40.10, 4 vCPU / 8 GB / 80 GB.
4. **CLIs inside the VM** (from your laptop):
   ```bash
   $ scp guests/agenthub/bootstrap.sh brendan@10.10.40.10:~/
   $ ssh brendan@10.10.40.10 'bash ~/bootstrap.sh'
   $ ssh brendan@10.10.40.10
   $ codex login --device-auth   # approve the code from your phone
   $ claude                      # open the printed URL to sign in
   $ agy                         # Antigravity CLI sign-in
   ```
   Google retired consumer Gemini CLI sign-ins on June 18, 2026; the Antigravity
   CLI (`agy`) is the replacement for Google AI Pro/Ultra plans.
5. **Snapshot:** `# qm snapshot 200 clean --description "fresh + CLIs signed in"`.
   Roll back any time with `qm rollback 200 clean`.
6. **PowerShell module** (from your PC, in the repo folder):
   ```powershell
   .\guests\agenthub\deploy-module.ps1
   ```
   Then in `pwsh` on the VM: `Invoke-Agent 'Reply with PONG'` should print one
   successful row each for codex, claude and agy. Logs go to `~/agenthub/logs/*.jsonl`.
6. **Monitoring:** open `http://10.10.10.11:3001`, create the admin account, add
   ping checks for fw01, sw01, pve01, apps, agenthub, and an HTTP check for
   `https://10.10.10.10:8006`.

## Stage 5 — Cutover

Pick a quiet hour; expect about 15 minutes offline. Rollback = put the ONT
cable back into the Verizon router's WAN port.

1. Download a fresh OPNsense config backup.
2. Move the **ONT Ethernet cable** from the Verizon router's WAN port to the
   S13's WAN port (`igc0`).
3. In OPNsense: Interfaces → WAN, turn **Block private networks** and
   **Block bogon networks** back on. Check that WAN gets a public IP.
   Fios may hold the old lease for the Verizon router's MAC: if WAN stays empty,
   power-cycle the ONT (or its power supply) for 2 minutes.
4. Move the six **house drops** from the Verizon router to switch ports 3–8
   (patch panel → switch once the rack is in).
5. **Verizon router → access point:** factory-reset it, log in on its own LAN,
   turn **DHCP off**, set its LAN IP to `10.10.20.2/24`, keep (or re-enter) the
   old Wi-Fi name and password. Connect one of its **LAN** ports (not WAN) to a
   TRUSTED wall jack; ideally move it upstairs to a central room.
6. **WireGuard:** VPN → WireGuard → Instances: new instance, listen port
   `51820`, tunnel address `10.10.99.1/24`. Add a peer per device
   (`10.10.99.2/32` phone, `.3/32` laptop). Assign the instance as interface
   WG, add a WAN rule passing UDP 51820 to "This Firewall", and a WG rule
   passing WG net to MGMT, TRUSTED, LAB. Your Fios IP can change: set up
   dynamic DNS (os-ddclient plugin) before relying on it away from home.
7. Update the UPS NUT client on OPNsense if you haven't (Stage 3.7).

## Stage 6 — Validation and recovery

| Check | How | Expect |
|---|---|---|
| Internet from TRUSTED | Laptop on a wall jack | Public sites load, address 10.10.20.x |
| Wi-Fi | Phone on old SSID | Address 10.10.20.x |
| DNS names | `nslookup pve01.home.arpa` | 10.10.10.10 |
| Agents isolated | In agenthub: `ping 10.10.30.10` | Fails |
| Agents online | In agenthub: `curl -I https://example.com` | 200 |
| IoT isolated | Device on port 13: ping 10.10.20.x | Fails |
| UPS | `upsc apc@localhost ups.status` on pve01 | `OL` |
| Backups | Datacenter → Backup → Run now | Job succeeds |
| VPN | Phone on cellular, WireGuard on, open `https://10.10.10.1` | Login page |

**Recovery from the local console** (monitor + keyboard at the rack; USB
switch selects the box; monitor input selects the picture):

- **No internet / OPNsense broken:** S13 console → option 13 restores a previous
  configuration from the local history, or option 4 resets to factory defaults
  and you restore your downloaded backup in the web UI.
- **Locked out of Proxmox network:** M920q console → log in as root → fix
  `/etc/network/interfaces` → `ifreload -a`.
- **Bad agent run:** `qm rollback 200 clean`.
- **Total fallback:** ONT cable back into the Verizon router's WAN and the
  house works as it did before.

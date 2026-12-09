# HomeLab: context for Claude Code

Brendan's homelab: OPNsense firewall, a TP-Link VLAN switch, and one Proxmox host. It runs
self-hosted apps and an isolated VM ("AgentHub") that drives the AI CLIs (Codex, Claude Code,
Antigravity) on his own subscriptions. `inventory.yaml` is the source of truth;
`docs/runbook.md` is the step-by-step build.

**Last updated:** 2026-12-08. Phase 1 build is done, but the network is still in **staging**
(see "Open items").

## Rules

- **No secrets in git.** Keys, passwords, OPNsense backups (`config-*.xml`), WireGuard configs and
  `.env` files are all git-ignored. Keep it that way.
- `guests/agenthub/user-data.yaml` stays a template with `REPLACE_WITH_YOUR_PUBLIC_KEY`. Paste the
  key in locally, copy the file to pve01, then `git checkout` the file. Never commit the key.
- `proxmox/nut/*` passwords stay `CHANGE_ME` in the repo. Set the real ones on the host only.
- Line endings are LF (`.gitattributes`). Brendan's Windows git uses `core.autocrlf=true`.
- **The repo uses SHA-256 object format**, because the GitHub repo was created that way. Some tools
  (GitKraken, for example) may not fully support it.
- ISOs and images live in `images/` and are git-ignored.
- Brendan prefers tables and diagrams for options and comparisons.

## What's running

| Host | Role | Address | Network | Notes |
|---|---|---|---|---|
| fw01 | OPNsense 26.7 (Beelink) | 10.10.10.1 | MGMT + all VLAN gateways (.1) | igc0 = WAN, igc1 = LAN trunk |
| sw01 | TP-Link TL-SG116E | 10.10.10.2 | MGMT (VLAN 1, untagged) | Web UI is HTTP only, fixed to VLAN 1 |
| pve01 | Proxmox VE 9.3 (ThinkCentre M920q) | 10.10.10.10 | MGMT | NIC is **`nic0`** (Proxmox 9 naming). Storage is **ext4/LVM** (`local-lvm`), not ZFS |
| CT 110 `apps` | Debian 13 LXC, Docker | 10.10.30.10 | LAB | 2 cores, 6 GB RAM, 100 GB disk |
| CT 111 `monitor` | Debian 13 LXC, Uptime Kuma 2 (SQLite) | 10.10.10.11:3001 | MGMT | 1 core, 2 GB RAM, 16 GB disk |
| VM 200 `agenthub` | Ubuntu 24.04 cloud image | 10.10.40.10 | AGENTS | 4 cores, 8 GB RAM, 80 GB disk. User `brendan`. pwsh 7.7, codex, claude, agy in `~/.local/bin`, all signed in. Snapshot: `signed-in` (2026-12-08) |

## Networks

| Name | VLAN | Subnet | Can reach |
|---|---|---|---|
| MGMT | untagged (switch VLAN 1) | 10.10.10.0/24 | Everything |
| TRUSTED | 20 | 10.10.20.0/24 | Everything (wall jacks and, after cutover, Wi-Fi) |
| LAB | 30 | 10.10.30.0/24 | Internet + DNS on the firewall only |
| AGENTS | 40 | 10.10.40.0/24 | Internet + DNS on the firewall only |
| IOT | 50 | 10.10.50.0/24 | Internet + DNS on the firewall only |
| WireGuard (planned) | n/a | 10.10.99.0/24 | not set up yet |

Addressing on every subnet: gateway `.1`, static `.2–.99`, DHCP `.100–.199`. The domain is `home.arpa`.

**OPNsense:**
- DHCP: Dnsmasq serves LAN plus all four VLANs and listens on port 53053.
- DNS: Unbound on port 53 forwards `home.arpa` to 127.0.0.1:53053.
- Firewall rules:
  - Interface rule: TRUSTED → any.
  - Floating rules for LAB, AGENTS and IOT, in order:
    1. Pass DNS to This Firewall.
    2. Block to the `PrivateNets` alias (10/8, 172.16/12, 192.168/16).
    3. Pass to any.

**Switch ports:**

| Port | Connects to | VLAN membership |
|---|---|---|
| 1 | fw01 igc1 | trunk: untagged 1, tagged 20/30/40/50 |
| 2 | pve01 nic0 | trunk: same as port 1 |
| 3–8 | house wall drops | untagged 20 |
| 9–12 | spare | untagged 20 |
| 13–14 | IoT | untagged 50 |
| 15 | lab test port | untagged 30 |
| 16 | admin port | untagged 1 |

**pve01 `/etc/network/interfaces`:**
- `vmbr0` uses `bridge-ports nic0`, `bridge-vlan-aware yes` and `bridge-vids 2-4094`.
- The live host matches `proxmox/interfaces`. The installer omitted the VLAN-aware lines; they were added by hand.

## Staging vs final

**Now (staging):**
```
Fios ONT → Verizon router (WAN) → Verizon LAN port → fw01 igc0
```
- fw01's WAN gets a 192.168.1.x address from the Verizon router (double NAT).
- WAN "Block private networks" and "Block bogon networks" are **off** while staging.
- Wi-Fi clients are still on Verizon's 192.168.1.0/24, outside OPNsense, so they can't reach the lab.

**After cutover:**
```
ONT → fw01 igc0 directly
```
- The Verizon router becomes an access point: DHCP off, address 10.10.20.2, its LAN port plugged into a TRUSTED jack.
- Turn the two WAN block options back on.
- If WAN gets no address, power-cycle the ONT.

## Lessons from the build (gotchas)

- **Proxmox 9 names NICs `nic0`, `nic1`…, not `eno1`.**
- **The Proxmox installer keeps whatever IP it had during install.** pve01 came up on 192.168.1.245
  and had to be fixed by hand in `/etc/network/interfaces` and `/etc/hosts`.
- **`pveam available` lists both arm64 and amd64 templates.** `create-lxc.sh` filters for `_amd64`.
  An arm64 container fails with `sync_wait ... Failed to spawn`.
- **The Proxmox install is LVM**, so the guest scripts default to `STORAGE=local-lvm`. The ZFS
  ARC step in `post-install.sh` skips itself.
- **A USB Ethernet adapter with an all-zero MAC** (ASIX AX88772A on the laptop) worked with OPNsense
  but was silently dropped by the Linux bridge on pve01. Fixed by setting the adapter's "Network
  Address" to `02AABBCCDD10` in Windows Device Manager. Suspect this first if one host can reach the
  firewall but not pve01.
- **The cloud-init SSH key needs the `ssh-ed25519 ` prefix.** cloud-init only runs on first boot,
  so a bad key means rebuilding the VM (`qm destroy 200 --purge`, then rerun `create-vm.sh`).
- **The OPNsense console is FreeBSD.** An `ok` prompt is the boot loader: type `boot`, and disable
  Secure Boot if that fails.
- **The OPNsense rules editor is the newer MVC version.** A rule that covers several interfaces
  becomes a *floating* rule. Order among the floating rules matters.
- **The AgentHub CLIs live in `~/.local/bin`**, which is only on PATH in a login shell. Over SSH
  use `bash -lc "..."`, or the commands look missing.
- **Codex's sandbox needs an AppArmor profile on Ubuntu 24.04.** The kernel sets
  `apparmor_restrict_unprivileged_userns=1`, so `bwrap` fails with `loopback: Failed RTM_NEWADDR` and
  Codex can't run commands or edit files. `bootstrap.sh` installs `bubblewrap` and
  `/etc/apparmor.d/bwrap`, which grants `userns` to `/usr/bin/bwrap` only.
- **AgentHub PowerShell module** (`guests/agenthub/modules/AgentHub`, deployed with
  `deploy-module.ps1`): `Invoke-Codex`, `Invoke-Claude`, `Invoke-Agy` and `Invoke-Agent` (parallel)
  return objects (`Agent, Success, DurationSec, Response, Error, SessionId, Raw`…) and log JSONL to
  `~/agenthub/logs`. It only starts the official CLIs; never put subscription OAuth tokens into
  other tools (Anthropic policy).
  - CLI quirks it handles: `codex exec --json` prints JSONL events; `claude -p` and `agy` take
    `--output-format json`. **`agy -p` takes the prompt as its value**, so it is passed as
    `-p=<prompt>`. agy exits 0 even on errors; check `status`.
  - **agy has no read-only print mode.** Its default mode edits files; `--mode plan` writes a plan
    instead of answering. Codex is read-only by default, Claude refuses edits unless `-AllowEdits`.
- **The Easy Smart switch** saves changes when you apply them. It falls back to 192.168.0.1 when no
  DHCP server answers.

## Open items

1. **Cutover** (runbook final stage), then re-enable the WAN block options.
2. **WireGuard** on 51820/udp, 10.10.99.1/24, plus DDNS.
3. **NUT UPS monitoring:** pve01 as netserver, OPNsense os-nut as netclient. Set real passwords on
   the hosts.
4. **USB backup target** (`proxmox/backup-usb.sh`) and a backup schedule for the guests.
5. Optional: a locale fix in the LXCs (`locale-gen en_US.UTF-8`) to silence perl warnings.

## Where things are

| Path | What |
|---|---|
| `inventory.yaml` | Networks, hosts, guests, switch port plan |
| `docs/runbook.md` | Build stages 0–5, validation, recovery |
| `proxmox/` | `interfaces`, `post-install.sh`, `backup-usb.sh`, `nut/` |
| `guests/create-lxc.sh` | Creates CT 110 and CT 111 (idempotent) |
| `guests/agenthub/` | `create-vm.sh`, `user-data.yaml` (template), `bootstrap.sh`, `profile.ps1`, `deploy-module.ps1`, `modules/AgentHub/` |

Clones: desktop `C:\Users\blair\Workspace\HomeLab\HomeLab`, laptop `~\Documents\HomeLab`.
The GitHub repo is `blaird96/HomeLab` (private).

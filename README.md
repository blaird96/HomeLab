# HomeLab

Configuration and setup scripts for the home lab: OPNsense firewall, TP-Link
switch VLANs, a Proxmox VE host, and its guests (apps, monitoring, AgentHub).

**Start with [`docs/runbook.md`](docs/runbook.md)** — it walks through every
stage in order and points at the files below when you need them.

| Path | What it is | Runs on |
|---|---|---|
| `inventory.yaml` | Source of truth: networks, IPs, hosts, switch ports | — |
| `docs/runbook.md` | Step-by-step setup and recovery manual | — |
| `proxmox/post-install.sh` | Repos, updates, ZFS ARC cap, snippets, timezone | pve01 (root) |
| `proxmox/interfaces` | VLAN-aware bridge for `/etc/network/interfaces` | pve01 |
| `proxmox/backup-usb.sh` | Formats a USB drive as backup storage | pve01 (root) |
| `proxmox/nut/` | UPS shutdown (NUT server + OPNsense client) | pve01, fw01 |
| `guests/create-lxc.sh` | CT 110 apps (Docker) and CT 111 monitor (Uptime Kuma) | pve01 (root) |
| `guests/agenthub/create-vm.sh` | VM 200 from the Ubuntu 24.04 cloud image | pve01 (root) |
| `guests/agenthub/user-data.yaml` | cloud-init: user, SSH key, base packages | VM 200 |
| `guests/agenthub/bootstrap.sh` | pwsh 7, Codex, Claude Code, Antigravity CLIs | VM 200 (user) |
| `guests/agenthub/modules/AgentHub/` | PowerShell module: `Invoke-Codex`, `Invoke-Claude`, `Invoke-Agy`, `Invoke-Agent` | VM 200 (user) |
| `guests/agenthub/deploy-module.ps1` | Copies the module and pwsh profile to VM 200 | your PC |

## Rules for this repo

- **No secrets in git.** Files use `CHANGE_ME` / `REPLACE_WITH_...`
  placeholders. Edit copies on the target machine, or keep real values in a
  password manager. `.gitignore` blocks common secret files.
- **Change addresses in `inventory.yaml` first**, then update the files that use them.
- Scripts are idempotent where possible and refuse to run as the wrong user.

## Network at a glance

| Network | VLAN | Subnet | Purpose |
|---|---|---|---|
| MGMT | 1 untagged | 10.10.10.0/24 | Firewall, switch, Proxmox, monitoring |
| TRUSTED | 20 | 10.10.20.0/24 | Household devices, Wi-Fi |
| LAB | 30 | 10.10.30.0/24 | Self-hosted apps |
| AGENTS | 40 | 10.10.40.0/24 | AgentHub VM, internet only |
| IOT | 50 | 10.10.50.0/24 | Wired smart devices, internet only |
| WIREGUARD | — | 10.10.99.0/24 | Remote access |

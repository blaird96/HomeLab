#!/usr/bin/env bash
# bootstrap.sh — run as your normal user (brendan) inside the agenthub VM.
# Installs PowerShell 7 and the three subscription CLIs, then prints the
# sign-in steps. Safe to re-run.
#
# The CLIs use their vendors' official installers (curl | sh). If you'd rather
# read an installer first: curl -fsSL <url> -o installer.sh; less installer.sh
set -euo pipefail

[[ $EUID -ne 0 ]] || { echo "Run as your normal user, not root." >&2; exit 1; }

echo "== PowerShell 7 (Microsoft repository)"
if ! command -v pwsh >/dev/null; then
  # shellcheck disable=SC1091
  source /etc/os-release
  wget -q "https://packages.microsoft.com/config/ubuntu/${VERSION_ID}/packages-microsoft-prod.deb" -O /tmp/packages-microsoft-prod.deb
  sudo dpkg -i /tmp/packages-microsoft-prod.deb
  rm /tmp/packages-microsoft-prod.deb
  sudo apt-get update
  sudo apt-get install -y powershell
fi
pwsh -NoLogo -Command '$PSVersionTable.PSVersion.ToString()'

echo "== Codex CLI (ChatGPT plan)"
command -v codex >/dev/null || curl -fsSL https://chatgpt.com/codex/install.sh | sh

echo "== Claude Code (Claude Pro/Max plan)"
command -v claude >/dev/null || curl -fsSL https://claude.ai/install.sh | bash

echo "== Antigravity CLI (Google AI plan; replaced consumer Gemini CLI in June 2026)"
command -v agy >/dev/null || curl -fsSL https://antigravity.google/cli/install.sh | bash

# Installers put binaries in ~/.local/bin; make sure it's on PATH for future shells.
if ! grep -q 'HOME/.local/bin' ~/.bashrc; then
  echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
fi
export PATH="$HOME/.local/bin:$PATH"

echo "== Workspace"
mkdir -p ~/agenthub/{workspace,logs,modules}

echo
echo "Installed versions:"
for c in pwsh codex claude agy; do
  printf '  %-7s ' "$c"; "$c" --version 2>/dev/null | head -1 || echo "not found (open a new shell and retry)"
done

cat <<'EOF'

Next, sign in to each CLI (one time per VM):
  codex login --device-auth     # prints a code; approve it at the URL on any device
  claude                        # prints a sign-in URL; open it on your phone or laptop
  agy                           # follow its sign-in prompt

Then, from the Proxmox host, snapshot the clean state:
  qm snapshot 200 clean --description "fresh install + CLIs, signed in"
EOF

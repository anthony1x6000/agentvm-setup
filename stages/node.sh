#!/usr/bin/env bash
# agentvm-node.sh — install pnpm (standalone) and Node.js LTS for the current user.
# Run as the normal user (NOT root):  ./agentvm-node.sh
set -euo pipefail

[[ $EUID -ne 0 ]] || { echo "run as your normal user, not root"; exit 1; }

export PNPM_HOME="${PNPM_HOME:-$HOME/.local/share/pnpm}"

# 1. pnpm via the official standalone installer (no system node needed)
if ! command -v pnpm >/dev/null && [[ ! -x $PNPM_HOME/bin/pnpm && ! -x $PNPM_HOME/pnpm ]]; then
  curl -fsSL https://get.pnpm.io/install.sh | env SHELL="$(command -v bash)" sh -
fi
export PATH="$PNPM_HOME/bin:$PNPM_HOME:$PATH"

# 2. Node LTS, managed by pnpm (switchable later with `pnpm env use --global <ver>`)
pnpm env use --global lts

# 3. make sure future shells see both
grep -q 'PNPM_HOME' "$HOME/.bashrc" 2>/dev/null || cat >> "$HOME/.bashrc" <<EOF

# pnpm
export PNPM_HOME="$PNPM_HOME"
case ":\$PATH:" in *":\$PNPM_HOME/bin:"*) ;; *) export PATH="\$PNPM_HOME/bin:\$PNPM_HOME:\$PATH" ;; esac
EOF

echo "pnpm $(pnpm -v) | node $(node -v)"

#!/bin/bash
# Sign in to Claude in the browser and save the long-lived token to .env, readable only by you.
# The token belongs to Claude Code and your own subscription. Never commit or share it.
set -euo pipefail
cd "$(dirname "$0")/.."; umask 077
raw=$(mktemp); trap 'rm -f "$raw"' EXIT
COLUMNS=300; stty cols 300 2>/dev/null || true
script -q "$raw" claude setup-token
python3 - "$raw" <<'P'
import re, sys, os
text = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07", "", open(sys.argv[1], errors="replace").read())
found = re.findall(r"sk-ant-oat[A-Za-z0-9_-]{60,}", text)
if not found: sys.exit("No token found. Nothing was saved.")
lines = [l for l in open(".env").read().splitlines() if not l.startswith("CLAUDE_CODE_OAUTH_TOKEN=")] if os.path.exists(".env") else []
open(".env", "w").write("\n".join(lines + ["CLAUDE_CODE_OAUTH_TOKEN=" + max(found, key=len)]) + "\n"); os.chmod(".env", 0o600)
P
clear; echo "Signed in. The token is saved in .env. You can close this window."

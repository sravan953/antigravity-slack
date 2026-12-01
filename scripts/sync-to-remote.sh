#!/usr/bin/env bash
set -euo pipefail

# Push Slack MCP (direct HTTP Bearer mode — zero Node/npx required on remote)
# and Slack's 9 official Antigravity skills from your local machine to any SSH remote.
#
# Usage:
#   ./scripts/sync-to-remote.sh <ssh-host> [--no-skills]

SKILLS_REPO="https://github.com/slackapi/slack-skills-plugin.git"
INSTALL_SKILLS=1

if [[ $# -lt 1 || "$1" == "-h" || "$1" == "--help" ]]; then
  cat <<'EOF'
Usage: ./scripts/sync-to-remote.sh <ssh-host> [--no-skills]

Reads your already-minted xoxp- user token locally from SLACK_MCP_TOKEN or
~/.mcp-auth/mcp-remote-v1/*_tokens.json, then safely merges the direct HTTP
Slack MCP server into ~/.gemini/config/mcp_config.json (chmod 600) on <ssh-host>
over SSH without ever echoing the token or committing it to git.
EOF
  exit 0
fi

REMOTE="$1"
shift

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-skills)
      INSTALL_SKILLS=0
      shift
      ;;
    *)
      echo "Error: unknown option: $1" >&2
      exit 1
      ;;
  esac
done

command -v python3 >/dev/null 2>&1 || { echo "Error: python3 is required locally." >&2; exit 1; }
command -v ssh >/dev/null 2>&1 || { echo "Error: ssh is required locally." >&2; exit 1; }

TOKEN="${SLACK_MCP_TOKEN:-}"
if [[ -z "$TOKEN" ]]; then
  TOKEN="$(python3 - <<'PY'
import glob, json, os, sys
candidates = [
    os.path.expanduser("~/.mcp-auth/mcp-remote-v1/aef6a20279ec66a509a476857ba1634a_tokens.json"),
    *glob.glob(os.path.expanduser("~/.mcp-auth/mcp-remote-v1/*_tokens.json")),
]
seen = set()
for path in candidates:
    if path in seen or not os.path.isfile(path):
        continue
    seen.add(path)
    try:
        with open(path, "r", encoding="utf-8") as f:
            tok = json.load(f).get("access_token", "")
        if isinstance(tok, str) and tok.startswith("xoxp-"):
            sys.stdout.write(tok)
            sys.exit(0)
    except Exception:
        pass
sys.exit(1)
PY
  )" || {
    echo "Error: no xoxp- token found in SLACK_MCP_TOKEN or ~/.mcp-auth/mcp-remote-v1/." >&2
    echo "Complete OAuth locally first (./scripts/install.sh --mode oauth) or export SLACK_MCP_TOKEN." >&2
    exit 1
  }
fi

TOKEN="${TOKEN#Bearer }"
TOKEN="$(printf '%s' "$TOKEN" | tr -d '[:space:]')"
if [[ "$TOKEN" != xoxp-* ]]; then
  echo "Error: token must be a Slack User OAuth Token starting with 'xoxp-'." >&2
  exit 1
fi

echo "Syncing Slack MCP config to ${REMOTE}..."
# Pass the JSON entry over stdin so the token never appears in remote argv/ps output.
REMOTE_SCRIPT='
import json, os, sys

entry = json.loads(sys.stdin.read())
config_path = os.path.expanduser("~/.gemini/config/mcp_config.json")
os.makedirs(os.path.dirname(config_path), exist_ok=True)

data = {}
if os.path.exists(config_path) and os.path.getsize(config_path) > 0:
    with open(config_path, "r", encoding="utf-8") as f:
        loaded = json.load(f)
        if not isinstance(loaded, dict):
            raise ValueError("mcp_config.json root must be a JSON object")
        data = loaded

if "mcpServers" not in data or not isinstance(data["mcpServers"], dict):
    data["mcpServers"] = {}

data["mcpServers"]["slack"] = entry

with open(config_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")

os.chmod(os.path.realpath(config_path), 0o600)
print(f"Updated {config_path} (chmod 600).")
'

REMOTE_B64="$(printf '%s' "$REMOTE_SCRIPT" | base64 | tr -d '\n')"

SLACK_TOKEN_INTERNAL="$TOKEN" python3 -c '
import json, os
print(json.dumps({
    "serverUrl": "https://mcp.slack.com/mcp",
    "headers": {
        "Authorization": "Bearer " + os.environ["SLACK_TOKEN_INTERNAL"],
    },
}))
' | ssh "$REMOTE" "python3 -c 'import base64; exec(base64.b64decode(\"${REMOTE_B64}\"))'"
unset TOKEN

if [[ "$INSTALL_SKILLS" -eq 1 ]]; then
  echo "Installing/updating Slack's official skills on ${REMOTE}..."
  ssh "$REMOTE" "bash -lc '
    set -euo pipefail
    if command -v agy >/dev/null 2>&1; then
      agy plugin install https://github.com/slackapi/slack-skills-plugin
      exit 0
    fi
    mkdir -p \"\$HOME/.gemini/config/plugins\"
    TARGET=\"\$HOME/.gemini/config/plugins/slack-skills\"
    if [ -d \"\$TARGET/.git\" ]; then
      git -C \"\$TARGET\" pull --ff-only --quiet
    elif [ ! -e \"\$TARGET\" ]; then
      git clone --depth 1 --quiet ${SKILLS_REPO} \"\$TARGET\"
    fi
    echo \"Installed Slack skills into \$TARGET.\"
  '"
fi

echo "Done! Restart/reload Antigravity on ${REMOTE} and test with: 'List my Slack channels.'"

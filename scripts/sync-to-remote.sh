#!/usr/bin/env bash
set -euo pipefail

# Provision Slack's official MCP server and 9 official skills onto any SSH remote
# directly from your local machine — without committing any secrets to git.
#
# Modes:
#   --mode oauth (default)
#       Configures mcp-remote on the remote (using your local Slack App client_id & client_secret),
#       opens a one-time SSH tunnel (localhost:3334) so your local browser mints an independent
#       auto-refreshing OAuth token on the remote, and installs Slack's 9 official skills.
#   --mode copy-auth
#       Configures mcp-remote on the remote and copies your local ~/.mcp-auth/mcp-remote-v1/
#       token cache directly (no browser click, though sharing one refresh token across machines
#       may require re-auth after 12h when one side rotates).
#   --mode bearer
#       Pushes a direct HTTP Bearer header using your current xoxp- / xoxe.xoxp- access token
#       (zero Node/npx required on remote; note xoxe.xoxp- tokens expire after 12h).
#
# Usage:
#   ./scripts/sync-to-remote.sh <ssh-host> [--mode oauth|copy-auth|bearer] [--port 3334] [--no-skills] [--skip-auth]

MCP_URL="https://mcp.slack.com/mcp"
SKILLS_REPO="https://github.com/slackapi/slack-skills-plugin.git"
DEFAULT_SCOPES="search:read.public search:read.private search:read.im search:read.mpim search:read.files search:read.users channels:read channels:history groups:read groups:history im:read im:history mpim:read mpim:history chat:write reactions:read reactions:write files:read files:write canvases:read canvases:write emoji:read users:read users:read.email"

MODE="oauth"
PORT="3334"
INSTALL_SKILLS=1
SKIP_AUTH=0
LOCAL_MCP_CONFIG="${LOCAL_MCP_CONFIG:-$HOME/.gemini/config/mcp_config.json}"

usage() {
  cat <<'EOF'
Usage: ./scripts/sync-to-remote.sh <ssh-host> [OPTIONS]

Options:
  --mode <oauth|copy-auth|bearer>
                        Sync mode (default: oauth)
                          oauth     - mcp-remote + one-time SSH-tunneled browser auth (auto-refreshes forever)
                          copy-auth - mcp-remote + copy local ~/.mcp-auth cache (no browser prompt)
                          bearer    - direct HTTP Bearer header (no Node/npx on remote; xoxe.xoxp- expires in 12h)
  --port <port>         Callback port for mcp-remote / SSH tunnel (default: 3334)
  --skip-auth           In oauth mode, only write remote config + skills without launching the OAuth tunnel
  --no-skills           Skip installing Slack's 9 official skills on the remote
  -h, --help            Show this help message
EOF
}

if [[ $# -lt 1 || "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

REMOTE="$1"
shift

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      [[ $# -ge 2 ]] || { echo "Error: --mode requires an argument" >&2; exit 1; }
      MODE="$2"
      shift 2
      ;;
    --port)
      [[ $# -ge 2 ]] || { echo "Error: --port requires a port number" >&2; exit 1; }
      PORT="$2"
      shift 2
      ;;
    --skip-auth)
      SKIP_AUTH=1
      shift
      ;;
    --no-skills)
      INSTALL_SKILLS=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

command -v python3 >/dev/null 2>&1 || { echo "Error: python3 is required locally." >&2; exit 1; }
command -v ssh >/dev/null 2>&1 || { echo "Error: ssh is required locally." >&2; exit 1; }

REMOTE_MERGE_SCRIPT='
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
REMOTE_MERGE_B64="$(printf '%s' "$REMOTE_MERGE_SCRIPT" | base64 | tr -d '\n')"

read_local_oauth_creds() {
  # Prints 3 lines: client_id, client_secret, scopes (reads from env vars or local mcp_config.json).
  LOCAL_MCP_CONFIG="$LOCAL_MCP_CONFIG" DEFAULT_SCOPES="$DEFAULT_SCOPES" python3 - <<'PY'
import json, os, sys

cid = os.environ.get("SLACK_CLIENT_ID", "").strip()
csec = os.environ.get("SLACK_CLIENT_SECRET", "").strip()
scopes = os.environ.get("SLACK_SCOPES", "").strip()

cfg_path = os.path.expanduser(os.environ["LOCAL_MCP_CONFIG"])
if (not cid or not csec or not scopes) and os.path.isfile(cfg_path) and os.path.getsize(cfg_path) > 0:
    try:
        data = json.load(open(cfg_path, "r", encoding="utf-8"))
        slack = data.get("mcpServers", {}).get("slack", {})
        if isinstance(slack.get("oauth"), dict):
            cid = cid or str(slack["oauth"].get("clientId", "")).strip()
            csec = csec or str(slack["oauth"].get("clientSecret", "")).strip()
        args = slack.get("args", [])
        if isinstance(args, list):
            for i, arg in enumerate(args):
                if arg == "--static-oauth-client-info" and i + 1 < len(args):
                    info = json.loads(args[i + 1])
                    cid = cid or str(info.get("client_id", "")).strip()
                    csec = csec or str(info.get("client_secret", "")).strip()
                elif arg == "--static-oauth-client-metadata" and i + 1 < len(args):
                    meta = json.loads(args[i + 1])
                    scopes = scopes or str(meta.get("scope", "")).strip()
    except Exception:
        pass

if not scopes:
    scopes = os.environ["DEFAULT_SCOPES"]

if not cid or not csec:
    sys.stderr.write("Error: could not find SLACK_CLIENT_ID / SLACK_CLIENT_SECRET in env or local mcp_config.json.\n")
    sys.exit(1)

print(cid)
print(csec)
print(scopes)
PY
}

detect_remote_npx() {
  ssh "$REMOTE" 'bash -lc '\''
    for cand in "$(command -v npx 2>/dev/null || true)" \
                "$HOME/.nvm/versions/node"/*/bin/npx \
                /usr/local/bin/npx /usr/bin/npx /opt/homebrew/bin/npx; do
      if [ -n "$cand" ] && [ -x "$cand" ]; then
        printf "%s\n" "$cand"
        exit 0
      fi
    done
    exit 1
  '\'''
}

install_remote_skills() {
  echo "Installing/updating Slack's 9 official skills on ${REMOTE}..."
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
}

case "$MODE" in
  oauth|copy-auth)
    CREDS="$(read_local_oauth_creds)"
    CLIENT_ID="$(printf '%s\n' "$CREDS" | sed -n '1p')"
    CLIENT_SECRET="$(printf '%s\n' "$CREDS" | sed -n '2p')"
    SCOPES="$(printf '%s\n' "$CREDS" | sed -n '3p')"
    unset CREDS

    REMOTE_NPX="$(detect_remote_npx)" || {
      echo "Error: npx (Node.js 18+) was not found on ${REMOTE}." >&2
      echo "Install Node.js on ${REMOTE}, or use '--mode bearer' for a 12-hour direct HTTP token without Node." >&2
      exit 1
    }
    REMOTE_NPX_DIR="$(dirname "$REMOTE_NPX")"

    echo "Writing Slack MCP (mcp-remote) config to ${REMOTE} (npx: ${REMOTE_NPX})..."
    CLIENT_ID_INTERNAL="$CLIENT_ID" \
    CLIENT_SECRET_INTERNAL="$CLIENT_SECRET" \
    SCOPES_INTERNAL="$SCOPES" \
    REMOTE_NPX_INTERNAL="$REMOTE_NPX" \
    REMOTE_NPX_DIR_INTERNAL="$REMOTE_NPX_DIR" \
    MCP_URL_INTERNAL="$MCP_URL" \
    PORT_INTERNAL="$PORT" \
    python3 -c '
import json, os

client_info = json.dumps({
    "client_id": os.environ["CLIENT_ID_INTERNAL"],
    "client_secret": os.environ["CLIENT_SECRET_INTERNAL"],
}, separators=(",", ":"))

client_metadata = json.dumps({
    "scope": os.environ["SCOPES_INTERNAL"],
}, separators=(",", ":"))

npx_dir = os.environ["REMOTE_NPX_DIR_INTERNAL"]
path_parts = [npx_dir, "/usr/local/bin", "/usr/bin", "/bin"]
dedup_path = ":".join(dict.fromkeys(p for p in path_parts if p))

entry = {
    "command": os.environ["REMOTE_NPX_INTERNAL"],
    "args": [
        "-y",
        "mcp-remote",
        os.environ["MCP_URL_INTERNAL"],
        os.environ["PORT_INTERNAL"],
        "--static-oauth-client-info",
        client_info,
        "--static-oauth-client-metadata",
        client_metadata,
    ],
    "env": {
        "PATH": dedup_path,
    },
}
print(json.dumps(entry))
' | ssh "$REMOTE" "python3 -c 'import base64; exec(base64.b64decode(\"${REMOTE_MERGE_B64}\"))'"

    if [[ "$INSTALL_SKILLS" -eq 1 ]]; then
      install_remote_skills
    fi

    if [[ "$MODE" == "copy-auth" ]]; then
      LOCAL_TOKEN_FILE="$HOME/.mcp-auth/mcp-remote-v1/aef6a20279ec66a509a476857ba1634a_tokens.json"
      [[ -f "$LOCAL_TOKEN_FILE" ]] || { echo "Error: local token cache not found at ${LOCAL_TOKEN_FILE}." >&2; exit 1; }
      echo "Copying ~/.mcp-auth/mcp-remote-v1 token cache to ${REMOTE}..."
      ssh "$REMOTE" 'mkdir -p "$HOME/.mcp-auth/mcp-remote-v1" && cat > "$HOME/.mcp-auth/mcp-remote-v1/aef6a20279ec66a509a476857ba1634a_tokens.json" && chmod 600 "$HOME/.mcp-auth/mcp-remote-v1/aef6a20279ec66a509a476857ba1634a_tokens.json"' < "$LOCAL_TOKEN_FILE"
      echo "Note: both machines now share one rotating refresh token. If one stops refreshing after 12h, re-run with '--mode oauth' so ${REMOTE} gets its own grant."
    elif [[ "$SKIP_AUTH" -eq 0 ]]; then
      echo ""
      echo "Starting one-time OAuth bootstrap over SSH tunnel (localhost:${PORT} -> ${REMOTE}:${PORT})..."
      echo "When your browser opens Slack, click 'Allow'. This step will finish automatically."
      BOOTSTRAP_SCRIPT='
import json, os, subprocess, sys, time

cfg = json.load(open(os.path.expanduser("~/.gemini/config/mcp_config.json"), "r", encoding="utf-8"))
slack = cfg["mcpServers"]["slack"]
env = os.environ.copy()
env.update(slack.get("env", {}))
# Prevent remote headless browser errors; mcp-remote still prints the auth URL to stderr.
env["BROWSER"] = "true"

token_file = os.path.expanduser("~/.mcp-auth/mcp-remote-v1/aef6a20279ec66a509a476857ba1634a_tokens.json")
if os.path.exists(token_file):
    os.remove(token_file)

proc = subprocess.Popen(
    [slack["command"], *slack["args"]],
    stdin=subprocess.PIPE,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.PIPE,
    env=env,
    text=True,
    bufsize=1,
)

try:
    for line in proc.stderr:
        sys.stdout.write(line)
        sys.stdout.flush()
        if "Proxy established" in line or "Connected to remote server" in line or os.path.exists(token_file):
            time.sleep(0.5)
            break
finally:
    proc.terminate()
    try:
        proc.wait(timeout=3)
    except Exception:
        proc.kill()

sys.exit(0 if os.path.exists(token_file) else 1)
'
      BOOTSTRAP_B64="$(printf '%s' "$BOOTSTRAP_SCRIPT" | base64 | tr -d '\n')"
      OPENED=0
      ssh -o ExitOnForwardFailure=yes -L "${PORT}:localhost:${PORT}" "$REMOTE" \
        "python3 -c 'import base64; exec(base64.b64decode(\"${BOOTSTRAP_B64}\"))'" | while IFS= read -r line; do
          printf '%s\n' "$line"
          if [[ "$OPENED" -eq 0 && "$line" == *"https://slack.com/oauth/"* ]]; then
            AUTH_URL="$(printf '%s' "$line" | sed -n 's/.*\(https:\/\/slack\.com\/oauth\/[^[:space:]]*\).*/\1/p')"
            if [[ -n "$AUTH_URL" ]] && command -v open >/dev/null 2>&1; then
              open "$AUTH_URL" >/dev/null 2>&1 || true
              OPENED=1
            fi
          fi
        done
      echo "✓ Authorized ${REMOTE} with its own independent auto-refreshing Slack OAuth token."
    fi
    unset CLIENT_ID CLIENT_SECRET SCOPES
    ;;

  bearer)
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
        if isinstance(tok, str) and (tok.startswith("xoxp-") or tok.startswith("xoxe.xoxp-")):
            sys.stdout.write(tok)
            sys.exit(0)
    except Exception:
        pass
sys.exit(1)
PY
      )" || {
        echo "Error: no xoxp- or xoxe.xoxp- token found in SLACK_MCP_TOKEN or ~/.mcp-auth/mcp-remote-v1/." >&2
        exit 1
      }
    fi

    TOKEN="${TOKEN#Bearer }"
    TOKEN="$(printf '%s' "$TOKEN" | tr -d '[:space:]')"
    if [[ "$TOKEN" != xoxp-* && "$TOKEN" != xoxe.xoxp-* ]]; then
      echo "Error: token must be a Slack User OAuth Token starting with 'xoxp-' or 'xoxe.xoxp-'." >&2
      exit 1
    fi
    if [[ "$TOKEN" == xoxe.xoxp-* ]]; then
      echo "Note: xoxe.xoxp- tokens expire after 12 hours. Use '--mode oauth' (default) for automatic token refresh." >&2
    fi

    echo "Syncing Slack MCP (direct HTTP Bearer mode) to ${REMOTE}..."
    SLACK_TOKEN_INTERNAL="$TOKEN" python3 -c '
import json, os
print(json.dumps({
    "serverUrl": "https://mcp.slack.com/mcp",
    "headers": {
        "Authorization": "Bearer " + os.environ["SLACK_TOKEN_INTERNAL"],
    },
}))
' | ssh "$REMOTE" "python3 -c 'import base64; exec(base64.b64decode(\"${REMOTE_MERGE_B64}\"))'"
    unset TOKEN

    if [[ "$INSTALL_SKILLS" -eq 1 ]]; then
      install_remote_skills
    fi
    ;;

  *)
    echo "Error: invalid --mode '${MODE}'. Expected 'oauth', 'copy-auth', or 'bearer'." >&2
    exit 1
    ;;
esac

echo "Done! Restart/reload Antigravity on ${REMOTE} and test with: 'List my Slack channels.'"

#!/usr/bin/env bash
set -euo pipefail

# Global Antigravity installer for Slack's official MCP server (https://mcp.slack.com/mcp)
# and Slack's official skills (https://github.com/slackapi/slack-skills-plugin).
#
# Modes:
#   --mode oauth    Configure mcp-remote OAuth bridge (best for macOS / desktops or apps with Token Rotation).
#   --mode bearer   Configure direct HTTP Bearer auth with an xoxp- user token (best for Linux / SSH remotes).
#   --skills-only   Install/update Slack's 9 official Antigravity skills without modifying mcp_config.json.

MCP_URL="https://mcp.slack.com/mcp"
SKILLS_REPO="https://github.com/slackapi/slack-skills-plugin.git"
DEFAULT_SCOPES="search:read.public search:read.private search:read.im search:read.mpim search:read.files search:read.users channels:read channels:history groups:read groups:history im:read im:history mpim:read mpim:history chat:write reactions:read reactions:write files:read files:write canvases:read canvases:write emoji:read users:read users:read.email"

MODE=""
PORT="3334"
INSTALL_SKILLS=1
SKILLS_ONLY=0
TOKEN_FROM_MCP_AUTH=0
MCP_CONFIG_PATH="${MCP_CONFIG_PATH:-$HOME/.gemini/config/mcp_config.json}"
PLUGINS_DIR="${PLUGINS_DIR:-$HOME/.gemini/config/plugins}"

usage() {
  cat <<'EOF'
Usage: ./scripts/install.sh [OPTIONS]

Options:
  --mode <oauth|bearer>   Authentication mode for https://mcp.slack.com/mcp
                            oauth  - mcp-remote OAuth bridge (desktops / initial sign-in)
                            bearer - direct HTTP Bearer xoxp- token (headless Linux / SSH remotes)
  --port <port>           Localhost OAuth callback port for --mode oauth (default: 3334)
  --token-from-mcp-auth   In bearer mode, read xoxp- token from ~/.mcp-auth/mcp-remote-v1/
  --skills                Install/update Slack's 9 official skills (default)
  --no-skills             Skip installing Slack's official skills
  --skills-only           Only install/update Slack's 9 official skills
  --config <path>         Override mcp_config.json path (default: ~/.gemini/config/mcp_config.json)
  -h, --help              Show this help message

Environment variables (to avoid interactive prompts):
  SLACK_MCP_TOKEN         xoxp- user token (used by --mode bearer)
  SLACK_CLIENT_ID         Slack App Client ID (used by --mode oauth)
  SLACK_CLIENT_SECRET     Slack App Client Secret (used by --mode oauth)
  SLACK_SCOPES            Space-separated user scopes override (optional)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      [[ $# -ge 2 ]] || { echo "Error: --mode requires an argument (oauth or bearer)" >&2; exit 1; }
      MODE="$2"
      shift 2
      ;;
    --port)
      [[ $# -ge 2 ]] || { echo "Error: --port requires a port number" >&2; exit 1; }
      PORT="$2"
      shift 2
      ;;
    --token-from-mcp-auth)
      TOKEN_FROM_MCP_AUTH=1
      shift
      ;;
    --skills)
      INSTALL_SKILLS=1
      shift
      ;;
    --no-skills)
      INSTALL_SKILLS=0
      shift
      ;;
    --skills-only)
      SKILLS_ONLY=1
      INSTALL_SKILLS=1
      shift
      ;;
    --config)
      [[ $# -ge 2 ]] || { echo "Error: --config requires a file path" >&2; exit 1; }
      MCP_CONFIG_PATH="$2"
      shift 2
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

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: required command '$1' is not installed or not on PATH." >&2
    exit 1
  fi
}

merge_mcp_config() {
  local config_path="$1"
  mkdir -p "$(dirname "$config_path")"

  # Reads the new "slack" server JSON object from stdin so secrets never appear in argv.
  python3 -c '
import json
import os
import sys

config_path = sys.argv[1]
slack_entry = json.loads(sys.stdin.read())

data = {}
if os.path.exists(config_path) and os.path.getsize(config_path) > 0:
    with open(config_path, "r", encoding="utf-8") as f:
        try:
            loaded = json.load(f)
            if isinstance(loaded, dict):
                data = loaded
            else:
                raise ValueError("mcp_config.json root must be a JSON object")
        except json.JSONDecodeError as exc:
            sys.stderr.write(f"Error: {config_path} contains invalid JSON: {exc}\n")
            sys.exit(1)

if "mcpServers" not in data or not isinstance(data["mcpServers"], dict):
    data["mcpServers"] = {}

data["mcpServers"]["slack"] = slack_entry

# Write in-place so symlinks (e.g., ~/.gemini/config/mcp_config.json -> ~/.gemini/antigravity/mcp_config.json) stay intact.
with open(config_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")

real_path = os.path.realpath(config_path)
os.chmod(real_path, 0o600)
' "$config_path"
}

install_slack_skills() {
  echo "Installing/updating Slack's official Antigravity skills..."
  if command -v agy >/dev/null 2>&1; then
    agy plugin install https://github.com/slackapi/slack-skills-plugin
    echo "Installed Slack skills via 'agy plugin install'."
    return
  fi

  require_cmd git
  local target_dir="${PLUGINS_DIR}/slack-skills"
  mkdir -p "$PLUGINS_DIR"

  if [[ -d "${target_dir}/.git" ]]; then
    git -C "$target_dir" pull --ff-only --quiet
    echo "Updated Slack skills plugin in ${target_dir}."
  elif [[ -e "$target_dir" ]]; then
    echo "Notice: ${target_dir} already exists and is not a git repo; skipping skills update."
  else
    git clone --depth 1 --quiet "$SKILLS_REPO" "$target_dir"
    echo "Installed Slack skills plugin into ${target_dir}."
  fi
}

if [[ "$SKILLS_ONLY" -eq 1 ]]; then
  install_slack_skills
  echo "Done. Start a new Antigravity session to pick up the Slack skills."
  exit 0
fi

if [[ -z "$MODE" ]]; then
  if [[ "$(uname -s)" == "Darwin" && -z "${SSH_CONNECTION:-}" ]]; then
    MODE="oauth"
  else
    MODE="bearer"
  fi
  echo "Auto-selected mode: ${MODE} (pass --mode oauth or --mode bearer to override)"
fi

require_cmd python3

case "$MODE" in
  bearer)
    TOKEN="${SLACK_MCP_TOKEN:-}"
    if [[ -z "$TOKEN" && "$TOKEN_FROM_MCP_AUTH" -eq 1 ]]; then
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
        echo "Error: could not find an xoxp- or xoxe.xoxp- access_token in ~/.mcp-auth/mcp-remote-v1/." >&2
        exit 1
      }
    fi

    if [[ -z "$TOKEN" ]]; then
      if [[ -t 0 ]]; then
        read -r -s -p "Enter your Slack User OAuth Token (xoxp-... or xoxe.xoxp-...): " TOKEN
        echo ""
      else
        echo "Error: SLACK_MCP_TOKEN is not set and stdin is not interactive." >&2
        echo "Set SLACK_MCP_TOKEN or run interactively in a terminal." >&2
        exit 1
      fi
    fi

    # Strip accidental "Bearer " prefix or surrounding whitespace
    TOKEN="${TOKEN#Bearer }"
    TOKEN="$(printf '%s' "$TOKEN" | tr -d '[:space:]')"

    if [[ "$TOKEN" == xoxb-* || "$TOKEN" == xoxe.xoxb-* ]]; then
      echo "Error: you provided a Bot User OAuth Token (xoxb-). Slack's MCP server requires a User OAuth Token (xoxp- or xoxe.xoxp-)." >&2
      exit 1
    fi
    if [[ "$TOKEN" != xoxp-* && "$TOKEN" != xoxe.xoxp-* ]]; then
      echo "Error: token does not start with 'xoxp-' or 'xoxe.xoxp-'. Aborting so we don't write an invalid token." >&2
      exit 1
    fi
    if [[ "$TOKEN" == xoxe.xoxp-* ]]; then
      echo "Note: xoxe.xoxp- tokens expire after 12 hours. For automatic token refresh, use '--mode oauth' instead." >&2
    fi

    SLACK_TOKEN_INTERNAL="$TOKEN" MCP_URL_INTERNAL="$MCP_URL" python3 - <<'PY' | merge_mcp_config "$MCP_CONFIG_PATH"
import json, os
entry = {
    "serverUrl": os.environ["MCP_URL_INTERNAL"],
    "headers": {
        "Authorization": "Bearer " + os.environ["SLACK_TOKEN_INTERNAL"],
    },
}
print(json.dumps(entry))
PY
    unset TOKEN
    echo "Configured Slack MCP (direct HTTP Bearer mode) in ${MCP_CONFIG_PATH} (chmod 600)."
    ;;

  oauth)
    require_cmd node
    require_cmd npx
    NPX_BIN="$(command -v npx)"
    NPX_DIR="$(dirname "$NPX_BIN")"
    SCOPES="${SLACK_SCOPES:-$DEFAULT_SCOPES}"

    CLIENT_ID="${SLACK_CLIENT_ID:-}"
    CLIENT_SECRET="${SLACK_CLIENT_SECRET:-}"

    if [[ -z "$CLIENT_ID" ]]; then
      if [[ -t 0 ]]; then
        read -r -p "Enter your Slack App Client ID: " CLIENT_ID
      else
        echo "Error: SLACK_CLIENT_ID is not set and stdin is not interactive." >&2
        exit 1
      fi
    fi
    if [[ -z "$CLIENT_SECRET" ]]; then
      if [[ -t 0 ]]; then
        read -r -s -p "Enter your Slack App Client Secret: " CLIENT_SECRET
        echo ""
      else
        echo "Error: SLACK_CLIENT_SECRET is not set and stdin is not interactive." >&2
        exit 1
      fi
    fi

    CLIENT_ID="$(printf '%s' "$CLIENT_ID" | tr -d '[:space:]')"
    CLIENT_SECRET="$(printf '%s' "$CLIENT_SECRET" | tr -d '[:space:]')"
    [[ -n "$CLIENT_ID" && -n "$CLIENT_SECRET" ]] || { echo "Error: Client ID and Client Secret cannot be empty." >&2; exit 1; }

    CLIENT_ID_INTERNAL="$CLIENT_ID" \
    CLIENT_SECRET_INTERNAL="$CLIENT_SECRET" \
    NPX_BIN_INTERNAL="$NPX_BIN" \
    NPX_DIR_INTERNAL="$NPX_DIR" \
    MCP_URL_INTERNAL="$MCP_URL" \
    PORT_INTERNAL="$PORT" \
    SCOPES_INTERNAL="$SCOPES" \
    python3 - <<'PY' | merge_mcp_config "$MCP_CONFIG_PATH"
import json, os

client_info = json.dumps({
    "client_id": os.environ["CLIENT_ID_INTERNAL"],
    "client_secret": os.environ["CLIENT_SECRET_INTERNAL"],
}, separators=(",", ":"))

client_metadata = json.dumps({
    "scope": os.environ["SCOPES_INTERNAL"],
}, separators=(",", ":"))

npx_dir = os.environ["NPX_DIR_INTERNAL"]
path_parts = [npx_dir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
dedup_path = ":".join(dict.fromkeys(p for p in path_parts if p))

entry = {
    "command": os.environ["NPX_BIN_INTERNAL"],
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
PY
    unset CLIENT_ID CLIENT_SECRET
    echo "Configured Slack MCP (mcp-remote OAuth bridge on port ${PORT}) in ${MCP_CONFIG_PATH} (chmod 600)."
    echo "Ensure http://localhost:${PORT}/oauth/callback is saved under Redirect URLs in your Slack App."
    ;;

  *)
    echo "Error: invalid --mode '${MODE}'. Expected 'oauth' or 'bearer'." >&2
    exit 1
    ;;
esac

if [[ "$INSTALL_SKILLS" -eq 1 ]]; then
  install_slack_skills
fi

cat <<EOF

Next steps:
1. Open Antigravity -> Customizations -> Installed -> MCP Servers and restart "slack" (or reload Antigravity).
2. If using --mode oauth, approve the Slack OAuth prompt that opens in your browser.
3. Verify by asking your agent: "List my Slack channels."
EOF

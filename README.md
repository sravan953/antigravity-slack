# antigravity-slack

Connect **Google Antigravity** (App, IDE, CLI, and SSH remotes) to **Slack's official hosted MCP server** (`https://mcp.slack.com/mcp`) — plus Slack's 9 official agent skills (`slack-messaging`, `slack-search`, `slack-api`, `slack-docs`, `slack-cli`, `create-slack-app`, `test-slack-app`, `deploy-slack-app`, `block-kit`).

> **Why this repo exists:** Slack's official [`slackapi/slack-skills-plugin`](https://github.com/slackapi/slack-skills-plugin) ships skills only for Antigravity (its MCP server doesn't load in Antigravity yet), and `https://mcp.slack.com/mcp` does not support OAuth Dynamic Client Registration (DCR). This repo bridges that gap cleanly using your own user-scoped Slack App — so your agents can search and read every channel/DM you already have access to without inviting a bot to every channel.

---

## Quickstart (Ask Your Antigravity Agent)

Clone this repo on any machine and ask your Antigravity agent:

```bash
git clone https://github.com/sravan953/antigravity-slack.git
cd antigravity-slack
```

Then tell your agent:

> Follow `AGENTS.md` in this repo to install Slack MCP and skills globally for Antigravity.

---

## First-Time Setup (Desktop / macOS)

### 1. Create your Slack App (once)
1. Go to [api.slack.com/apps](https://api.slack.com/apps) → **Create New App** → **From an app manifest**.
2. Pick your Slack workspace, switch to the **JSON** tab, paste [`slack-app-manifest.json`](./slack-app-manifest.json), and click **Next → Create**.
   - *(Want read-only access? Remove `chat:write`, `reactions:write`, `files:write`, and `canvases:write` before creating.)*
3. In your new app's left sidebar:
   - Open **Agents & AI Apps** (App Assistant) and toggle **Model Context Protocol** **ON** *(required — without this, `mcp.slack.com/mcp` returns `400 Bad Request`)*.
   - Open **OAuth & Permissions → Redirect URLs** and confirm `http://localhost:3334/oauth/callback` is saved. *(Leave **Token Rotation** off if you want long-lived `xoxp-` tokens that also work on headless SSH remotes.)*
   - Request/complete workspace admin approval if your workspace requires it.
4. Open **Basic Information → App Credentials** and copy your **Client ID** and **Client Secret**.

### 2. Run the global installer
```bash
./scripts/install.sh --mode oauth
```
This safely merges `mcpServers.slack` into `~/.gemini/config/mcp_config.json` (`chmod 600`, preserving any existing servers) and installs Slack's 9 official skills into `~/.gemini/config/plugins/slack-skills` (or via `agy plugin install`).

### 3. Authorize & verify
1. In Antigravity, open **Customizations → Installed → MCP Servers** and click **⋮ → Restart** next to `slack` (or restart Antigravity).
2. Click **Allow** in the Slack OAuth tab that opens in your browser.
3. Ask your agent: *"List my Slack channels."*

---

## Installing on SSH Remotes (Headless Linux)

> **Important:** Slack's MCP OAuth endpoint (`oauth.v2.user.access`) always issues **12-hour rotating `xoxe.xoxp-` user tokens + a `refresh_token`** (even when Token Rotation is off in your Slack App). Because of that, **`--mode oauth` via `mcp-remote`** is recommended on SSH remotes too so tokens refresh automatically forever.

### Fastest: 1-Command Sync + SSH-Tunneled Auth from Your Mac
Once you've configured Slack locally on your Mac, run:

```bash
./scripts/sync-to-remote.sh <ssh-host>
```

What it does automatically:
1. Reads your Slack App `client_id` & `client_secret` from your local `~/.gemini/config/mcp_config.json` (never in git).
2. Auto-detects `npx` on `<ssh-host>` and merges the `mcp-remote` config into `~/.gemini/config/mcp_config.json` (`chmod 600`).
3. Installs Slack's 9 official skills on `<ssh-host>`.
4. Opens a temporary `ssh -L 3334:localhost:3334 <ssh-host>` tunnel and pops Slack's **Allow** screen in your Mac browser so `<ssh-host>` gets its **own independent auto-refreshing OAuth token** in `~/.mcp-auth/mcp-remote-v1/`.

Other sync modes if needed:
- `--mode copy-auth` — copies your local `~/.mcp-auth` token cache with no browser click (note: sharing one refresh token across two machines can require re-auth after 12h when one rotates).
- `--mode bearer` — pushes a direct HTTP Bearer header with zero Node/`npx` required on the remote (useful for quick sessions; `xoxe.xoxp-` tokens expire after 12h).

### Alternative: Clone Directly on the Remote
Forward port `3334` over SSH so your Mac browser can complete the one-time OAuth login:
```bash
ssh -L 3334:localhost:3334 <ssh-host>
git clone https://github.com/sravan953/antigravity-slack.git
cd antigravity-slack
./scripts/install.sh --mode oauth
```

---

## Security Notes

- **Zero secrets in git:** Tokens and client secrets are never stored in this repository. `.gitignore` blocks `.env`, `*_tokens.json`, and `mcp_config.json`.
- **File permissions:** Both scripts enforce `chmod 600` on `~/.gemini/config/mcp_config.json`.
- **User tokens (`xoxp-`) vs. Bot tokens (`xoxb-`):** Slack's MCP server only accepts `xoxp-` user tokens and inherits your exact Slack workspace permissions.

## License

MIT

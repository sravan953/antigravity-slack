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

### Fastest: 1-Command Sync from Your Mac (No Node/`npx` Needed on Remote)
Once you have authenticated locally via `--mode oauth`, your user token (`xoxp-...`) is cached in `~/.mcp-auth/mcp-remote-v1/`. Push direct HTTP Bearer auth + Slack's 9 skills to any SSH host in one command:

```bash
./scripts/sync-to-remote.sh <ssh-host>
```

- Uses Antigravity's native Streamable HTTP transport (`serverUrl: "https://mcp.slack.com/mcp"`) on the remote — **no Node.js, no `npx`, no browser, and no port `3334` conflicts**.
- Streams credentials over `stdin` (never in remote process argv or git) and sets `chmod 600 ~/.gemini/config/mcp_config.json`.

### Alternative: Clone Directly on the Remote
If you already have your `xoxp-` user token:
```bash
git clone https://github.com/sravan953/antigravity-slack.git
cd antigravity-slack
./scripts/install.sh --mode bearer
```

If you prefer an independent OAuth flow on the remote (e.g., if Token Rotation is enabled on your Slack App), forward port `3334` over SSH:
```bash
ssh -L 3334:localhost:3334 <ssh-host>
# Then on the remote:
./scripts/install.sh --mode oauth
```

---

## Security Notes

- **Zero secrets in git:** Tokens and client secrets are never stored in this repository. `.gitignore` blocks `.env`, `*_tokens.json`, and `mcp_config.json`.
- **File permissions:** Both scripts enforce `chmod 600` on `~/.gemini/config/mcp_config.json`.
- **User tokens (`xoxp-`) vs. Bot tokens (`xoxb-`):** Slack's MCP server only accepts `xoxp-` user tokens and inherits your exact Slack workspace permissions.

## License

MIT

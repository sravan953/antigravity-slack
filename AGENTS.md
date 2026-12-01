# Agent Instructions: Installing Slack MCP & Skills for Antigravity

When the user clones this repository and asks you to install Slack for Antigravity, follow this runbook.

## Security Rules (Always Follow)

- **Never** ask the user to paste a Slack token (`xoxp-...`) or `client_secret` into chat. Have them run `./scripts/install.sh` in their own terminal (which uses hidden `read -s` prompts or environment variables), or run `./scripts/sync-to-remote.sh <ssh-host>` from a machine that is already authenticated.
- **Never** echo or log tokens, client secrets, or `~/.mcp-auth/` file contents.
- **Never** use a Bot User OAuth Token (`xoxb-...`) with `https://mcp.slack.com/mcp` — Slack's official MCP server requires a **User OAuth Token (`xoxp-...`)**.

## Step 1: Decide the Install Mode

Slack's MCP OAuth endpoint (`oauth.v2.user.access`) always issues **12-hour rotating `xoxe.xoxp-` user tokens with a `refresh_token`** (even when Token Rotation is off in Slack App settings). Because of that, **`--mode oauth` (`mcp-remote`)** is recommended on **both desktops and SSH remotes** so tokens auto-refresh indefinitely.

1. **Check the environment:**
   - **SSH remote (pushed from a local Mac/laptop already configured with Slack):** The fastest path is running `./scripts/sync-to-remote.sh <ssh-host>` from the user's laptop — it writes the remote `mcp-remote` config, installs the 9 Slack skills, and opens a one-time `ssh -L 3334:localhost:3334` tunnel so the remote mints its own independent auto-refreshing OAuth token.
   - **macOS / Linux Desktop (or SSH remote over `ssh -L 3334:localhost:3334 <host>`):** Use **`--mode oauth`** (`mcp-remote` OAuth bridge on `http://localhost:3334/oauth/callback`).
     - Verify `node` and `npx` are installed first.
     - Ensure the user has created their Slack App from `slack-app-manifest.json` at <https://api.slack.com/apps>, toggled **Agents & AI Apps → Model Context Protocol** ON (required or Slack returns `400 Bad Request`), and saved `http://localhost:3334/oauth/callback` under **OAuth & Permissions → Redirect URLs**.
     - Have the user run `./scripts/install.sh --mode oauth` in their terminal so their Client ID and Client Secret are written directly to `~/.gemini/config/mcp_config.json` (`chmod 600`) without appearing in chat.
   - **No-Node fallback (`--mode bearer`):** Only use if Node.js/`npx` cannot be installed on the remote — accepts `xoxp-` or `xoxe.xoxp-`, but note that `xoxe.xoxp-` tokens expire after 12 hours.

## Step 2: Install Slack's Official Skills

`./scripts/install.sh` installs Slack's 9 official skills from `https://github.com/slackapi/slack-skills-plugin` automatically (via `agy plugin install` if `agy` is installed, otherwise cloned into `~/.gemini/config/plugins/slack-skills`).

If the user only wants the skills installed right now (e.g., while they set up their Slack App), you can run:

```bash
./scripts/install.sh --skills-only
```

## Step 3: Reload & Verify

1. Tell the user to open **Customizations → Installed → MCP Servers** in Antigravity and click **⋮ → Restart** next to `slack` (or reload/restart Antigravity).
   - In `--mode oauth`, a browser tab will open to Slack's **Allow** screen; once approved, `mcp-remote` caches the token in `~/.mcp-auth/mcp-remote-v1/` and connects automatically.
   - If the `slack` dot stays blinking orange and no browser tab appeared, check background browser windows or quit and reopen Antigravity.
2. Once `slack` is green, verify by calling `slack_list_user_channels`.

## Common Pitfalls

- **`Unauthorized` (`missing_authorization_header` or rejected token):** Usually caused by pasting a Bot Token (`xoxb-`) instead of a User Token (`xoxp-`), or OAuth not completed yet.
- **`400 Bad Request` from `mcp.slack.com/mcp`:** **Model Context Protocol** is not toggled ON under **Agents & AI Apps** in the Slack App settings.
- **`redirect_uri did not match any configured URIs`:** Make sure `http://localhost:3334/oauth/callback` (exact match, `http`, no trailing slash) was added **and saved** via the green **Save URLs** button in Slack's **OAuth & Permissions → Redirect URLs**.
- **No static `xoxp-` token visible on Slack's dashboard:** Expected once MCP/PKCE/granular search scopes are enabled — run `--mode oauth` once on a desktop (or over `ssh -L 3334:localhost:3334 <host>`) to mint the token into `~/.mcp-auth/mcp-remote-v1/`, then reuse it on remotes with `sync-to-remote.sh`.

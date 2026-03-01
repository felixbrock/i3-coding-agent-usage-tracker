# i3-coding-agent-usage-tracker

See your Claude Code and Codex rate limits directly in your i3 status bar.

```
Claude 46% | Codex 100%  |  142G  |  MEM 60%  |  CPU 00%  |  75.0°C
```

No more guessing how much usage you have left. One install, automatic account detection, and it just works.

## What it does

- Auto-detects your Claude Code and Codex accounts from local credential files
- Shows remaining rate-limit percentage in your i3blocks status bar
- Provides a detailed terminal report via `agent-usage`
- Refreshes every 2 minutes

### Terminal report

```
$ agent-usage
Account            Type        Used%    Left%      Bar Reset                Status
------------------ -------- -------- -------- -------- -------------------- ------
Claude             claude      54.0%    46.0% ####---- 20:00                ok
Codex              codex        0.0%   100.0% -------- 20:06                ok
```

## Requirements

- Linux with [i3wm](https://i3wm.org/) and [i3blocks](https://github.com/vivien/i3blocks)
- `bash`, `curl`, `jq`
- At least one of:
  - [Claude Code](https://docs.anthropic.com/en/docs/claude-code) (logged in)
  - [Codex CLI](https://github.com/openai/codex) (logged in via ChatGPT or API key)

## Install

```bash
git clone https://github.com/felixbrockmeier/i3-coding-agent-usage-tracker.git
cd i3-coding-agent-usage-tracker
bash install.sh
```

That's it. The installer:

1. Symlinks `agent-usage` and `agent-usage-i3block` to `~/.local/bin/`
2. Ensures `~/.local/bin` is on your `PATH`
3. Auto-discovers accounts from:
   - `~/.claude/.credentials.json` (Claude Code OAuth)
   - `~/.codex/auth.json` (Codex ChatGPT OAuth or API key)
   - Environment variables matching `CLAUDE_*_TOKEN` or `OPENAI_*_KEY`
4. Writes config to `~/.config/agent-usage/accounts.json`
5. Detects your i3blocks config (from your i3 config `status_command`) and adds a `[coding_usage]` block
6. Signals i3blocks to refresh immediately

### Uninstall

```bash
# Remove the i3blocks block (between the >>> agent-usage >>> markers) from your i3blocks config
# Then:
rm ~/.local/bin/agent-usage ~/.local/bin/agent-usage-i3block ~/.local/bin/codex-api-usage
rm -rf ~/.config/agent-usage
```

## How it works

### Claude Code

Reads the OAuth token from `~/.claude/.credentials.json` and calls the Anthropic usage API:

```
GET https://api.anthropic.com/api/oauth/usage
Authorization: Bearer <token>
anthropic-beta: oauth-2025-04-20
```

Returns utilization percentage for the 5-hour rolling window.

### Codex (ChatGPT auth)

Reads the OAuth token and account ID from `~/.codex/auth.json` and calls:

```
GET https://chatgpt.com/backend-api/wham/usage
Authorization: Bearer <token>
ChatGPT-Account-Id: <account_id>
```

Returns `rate_limit.primary_window.used_percent` for the current window.

### Codex (API key)

If you use Codex with an OpenAI API key instead of ChatGPT login, the installer sets up the `codex-api-usage` helper which calls the OpenAI organization costs endpoint and compares against your configured monthly budget (`CODEX_MONTHLY_BUDGET_USD`, default `$100`).

## Configuration

Config lives at `~/.config/agent-usage/accounts.json`. The installer generates this automatically, but you can edit it by hand.

### Claude account

```json
{
  "name": "Claude",
  "type": "claude",
  "token_file": "/home/you/.claude/.credentials.json",
  "token_jq": ".claudeAiOauth.accessToken"
}
```

Auth options (pick one):
- `token_file` + `token_jq` — read token from a JSON file using a jq expression (recommended, installer default)
- `token_env` — name of an environment variable containing the token
- `token` — hardcoded token string (not recommended)

### Codex account (ChatGPT OAuth)

```json
{
  "name": "Codex",
  "type": "codex",
  "auth_mode": "chatgpt",
  "auth_file": "/home/you/.codex/auth.json"
}
```

### Codex account (API key)

```json
{
  "name": "Codex API",
  "type": "codex",
  "auth_mode": "api_key",
  "command": "OPENAI_API_KEY=$OPENAI_API_KEY MONTHLY_BUDGET_USD=100 codex-api-usage"
}
```

### Multiple accounts

The installer auto-discovers all accounts it can find. You can also add multiple Claude or Codex accounts manually — each gets its own row in the report and contributes to the status bar.

### Override config path

```bash
AGENT_USAGE_CONFIG=/path/to/accounts.json agent-usage
```

## Files

```
bin/agent-usage           # Terminal report tool
bin/agent-usage-i3block   # i3blocks blocklet (outputs full_text + short_text)
bin/codex-api-usage       # Helper for Codex API key billing lookup
install.sh                # One-command installer
examples/accounts.json    # Example config
```

## Troubleshooting

**"request_failed" in status column**
Your OAuth token may have expired. Re-login to Claude Code (`claude` in terminal) or Codex (`codex login`), then run `bash install.sh` again to regenerate the config.

**Block not showing in i3bar**
Make sure your i3 config uses i3blocks: `status_command i3blocks -c ~/.config/i3/i3blocks.conf`. After installing, reload i3 with `$mod+Shift+r`.

**Wrong i3blocks config patched**
The installer reads your i3 config to find the i3blocks config path. If it guesses wrong, move the `[coding_usage]` block between the `# >>> agent-usage >>>` markers to your actual i3blocks config file.

**Codex shows 0% used but you've been using it**
The Codex usage endpoint may take a few minutes to update after activity.

## License

MIT

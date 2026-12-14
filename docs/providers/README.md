# Tide Provider Docs & Contracts

Curated documentation for Tide v1 providers (**Claude**, **Antigravity**, **Codex**).

## Saved Official Docs

- `antigravity-cli-usage.md`: Official Google Antigravity CLI `/usage` & `agy usage --json` docs (CLI v1.5.22+).
- `anthropic-usage-cost-analytics-api.md` & `anthropic-usage-cost-api.md`: Anthropic Console/Enterprise organization API docs (note: individual Pro/Max rolling windows are not exposed via Admin API and use Claude Code OAuth `/api/oauth/usage`).

## Multi-Account Contracts (Hybrid Strategy: Zero-Config Default + App-Managed Additional Accounts)

| Provider | Account #1 (Zero-Config Default) | Additional Accounts (#2, #3...) | Primary Quota Endpoint / Command |
| --- | --- | --- | --- |
| **Antigravity** | System default `agy` CLI login | App-managed isolated `agy` profile directories | `agy usage --json` (low-frequency / manual refresh per Google polling guidance) |
| **Codex** | Read-only `~/.codex/auth.json` | App-owned Keychain OAuth slot (browser callback / device code) or custom `CODEX_HOME` dir | `GET https://chatgpt.com/backend-api/wham/usage` |
| **Claude** | Read-only `~/.claude/.credentials.json` (plus opt-in Keychain) | App-owned Keychain OAuth slot, custom `CLAUDE_CONFIG_DIR`, or opt-in `claude-swap` (`cswap --list --json`) | `GET https://api.anthropic.com/api/oauth/usage` (`anthropic-beta: oauth-2025-04-20`) |

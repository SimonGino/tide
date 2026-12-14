# Tide Engineering Rules

- **Boundary discipline**: Keep `TideCore` free of AppKit/SwiftUI. External IO (HTTP, CLI subprocesses, Keychain, filesystem) goes through protocols in `Sources/TideCore/Infra`.
- **Credential safety**:
  - Never trigger macOS Keychain UI prompts during background refreshes (`KeychainAccessGate` must fail closed).
  - Never mutate or overwrite foreign CLI credential files (`~/.codex/auth.json`, `~/.claude/.credentials.json`).
  - Never print tokens, cookies, or `Authorization` headers in logs or `tide-cli` output.
- **Polling hygiene**: Respect `Retry-After` on HTTP 429. Do not aggressively background-poll `agy usage --json`.
- **Verification**: Every PR must pass `swift build`, `swift test`, and a live CLI or app smoke check before landing.

<p align="center">
  <img src="assets/AppIcon-1024.png" width="112" alt="Tide App Icon" />
</p>

<h1 align="center">Tide</h1>

<p align="center">
  <strong>Native macOS menu bar utility for tracking AI model quotas across multiple accounts.</strong><br/>
  Claude · Antigravity · Codex — calm, private, zero-bloat SwiftUI.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-5E8B97" alt="macOS 15+" />
  <img src="https://img.shields.io/badge/Swift-6.0%2B-5E8B97" alt="Swift 6.0+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-5E8B97" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="assets/preview-light.png" width="320" alt="Tide Light Mode" />
  <img src="assets/preview-dark.png" width="320" alt="Tide Dark Mode" />
</p>

## Highlights

- **Multi-Account First**: Each provider stays one compact card with interactive account pills (`• 主力 7%`, `• 备用 78%`). Single-account providers automatically collapse to a clean header.
- **Zero-Noise Popover**: Unconfigured default providers are automatically hidden by default (configurable in Settings), while error and auth-expired notices remain visible.
- **Hybrid Account Setup**:
  - Account #1 auto-discovers your existing local CLI login read-only (zero setup).
  - Additional accounts use fully isolated profiles (`HOME=<dir> AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 agy login` for Antigravity, `CLAUDE_CONFIG_DIR` for Claude, `CODEX_HOME` for Codex), app-owned Keychain slots (`com.tide.secrets.*`), or `claude-swap` (`cswap --list --json`), with one-click Terminal login inside Settings.
- **Privacy & Safety Boundaries**:
  - Never prompts for macOS Keychain passwords in the background (`LAContext.interactionNotAllowed`).
  - Never mutates or overwrites foreign CLI credential files (`~/.codex/auth.json`, `~/.claude/.credentials.json`).
  - Respects HTTP `429 Retry-After` backoff and Google's low-frequency polling guidance for `agy usage --json`.
- **Core + CLI + Native App**: Clean SwiftPM split with `tide-cli` for scripting and JSON output.

## Download & Install

1. Download the latest `Tide-v*.dmg` (or `.zip`) from [GitHub Releases](https://github.com/SimonGino/tide/releases).
2. Drag `Tide.app` into `/Applications`.
3. **Remove macOS Gatekeeper quarantine (unsigned open-source build)**:

   Tide is a free, open-source app distributed with ad-hoc signing (not notarized with a paid Apple Developer certificate). Before the first launch, run:

   ```bash
   sudo xattr -r -d com.apple.quarantine /Applications/Tide.app
   ```

   Prefer building locally instead? See [Build from Source](#build-from-source) below.

## Supported Providers

| Provider | Quotas Shown | Primary Source |
| --- | --- | --- |
| **Claude** | `5h`, `7d`, `7d · Sonnet`, `7d · Fable` | OAuth usage endpoint (`~/.claude/.credentials.json`, isolated `CLAUDE_CONFIG_DIR`, opt-in Keychain, Tide Keychain, or `claude-swap`) |
| **Antigravity** | `Gemini · 5h/7d`, `Claude · 5h/7d` | Official `agy usage --json` (v1.5.22+, default or `HOME` + `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1` isolated profile) |
| **Codex** | `5h`, `7d`, `30d` | Read-only `~/.codex/auth.json`, isolated `CODEX_HOME`, or Tide Keychain slot |

See [docs/providers/README.md](docs/providers/README.md) for endpoint contracts and official references.

## Build from Source

Requires macOS 15+ and Swift 6.0+ (Xcode 16+).

```bash
# Run unit tests
swift test

# Run companion CLI
swift run tide-cli --all
swift run tide-cli --all --json

# Build and open Tide.app (menu bar app)
./scripts/bundle-app.sh release
open dist/Tide.app

# Package distributable DMG + ZIP + SHA256SUMS
./scripts/package-dmg.sh 0.1.0

# Preview multi-account UI with demo data
dist/Tide.app/Contents/MacOS/Tide --demo
```

## Architecture

- `Sources/TideCore`: Pure Swift domain models, boundary protocols (`HTTPClient`, `ProcessRunning`, `KeychainAccessing`), provider adapters, and `QuotaRefreshCoordinator`. Zero AppKit/SwiftUI dependencies.
- `Sources/TideCLI`: Companion CLI (`tide-cli`).
- `Sources/TideApp`: Native macOS SwiftUI `MenuBarExtra` popover and inset-grouped Settings window.
- `Tests/TideCoreTests`: Swift Testing unit & regression suites.

## License

MIT — see [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

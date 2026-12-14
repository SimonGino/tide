# Tide

Native macOS menu bar utility for tracking remaining model quotas across **Claude**, **Codex**, and **Antigravity**, with first-class multi-account support.

## Architecture

- `Sources/TideCore`: Pure Swift domain models, boundary protocols (`HTTPClient`, `ProcessRunning`, `KeychainAccessing`), provider adapters, and refresh coordination. Zero AppKit/SwiftUI dependencies.
- `Sources/TideCLI`: Companion CLI (`tide-cli`) for deterministic verification and scripting.
- `Sources/TideApp`: Native macOS SwiftUI menu bar app (`MenuBarExtra`) with Clam-inspired Provider Card + Account Pill Switcher layout.
- `docs/providers`: Pulled official provider documentation and verified quota endpoint contracts.

## Development

```bash
swift build
swift test
swift run tide-cli --version
```

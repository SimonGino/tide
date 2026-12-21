# Third-Party Licenses & Attributions

Tide is an independent native Swift project. The following MIT-licensed open-source projects informed parts of our provider contract design or icon assets:

1. **AI Usage** (`burakgon/ai-usage-menubar`) — MIT License
   - Source of monochrome brand vector SVG templates in `Sources/TideApp/Resources/ProviderIcons/` (`claude.svg`, `antigravity.svg`, `codex.svg`).
   - Provider marks remain trademarks of their respective owners (Anthropic, Google, OpenAI).

2. **CodexBar** (`steipete/CodexBar`) — MIT License
   - Architectural reference for macOS Keychain no-UI prompt containment (`KeychainAccessGate`), read-only `~/.codex/auth.json` discipline, and `claude-swap` (`cswap --list --json`) integration contract.

3. **OpenUsage** (`robinebers/openusage`) — MIT License
   - Architectural reference for multi-account isolated `agy` CLI profiles and `Core + CLI + App` SwiftPM package layout.

4. **magpie-remote** (`zxfccmm4/magpie-remote`) / **magpie** (`yetone/magpie`) — MIT License
   - Source of the official colored and monochrome brand icons under `TideIOS/TideIOSApp/Assets.xcassets/ColorBrandIcons/` (e.g. `magpie-logo`, `claude-color`, `codex-color`, `antigravity-color`, `gemini-color`, `openai`, `pi`, `deepseek-color`, `qwen-color`, and related provider marks), plus the routing-stage visual language.
   - Provider marks remain trademarks of their respective owners (Anthropic, OpenAI, Google, DeepSeek, Alibaba/Qwen, etc.).

import Darwin
import Foundation

public enum CLILoginOutputParser {
    /// Removes ANSI escape sequences (colors, cursor controls) from CLI/PTY output.
    public static func stripANSI(_ text: String) -> String {
        let pattern = "\u{001B}\\[[0-9;?]*[ -/]*[@-~]"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    /// Extracts the first OAuth / sign-in HTTPS URL emitted by `agy`, `claude`, or `codex` CLI.
    public static func extractAuthURL(from rawText: String) -> URL? {
        let clean = stripANSI(rawText)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let pattern = #"https://[^\s"'<>]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let nsRange = NSRange(clean.startIndex..<clean.endIndex, in: clean)
        for match in regex.matches(in: clean, options: [], range: nsRange) {
            guard let swiftRange = Range(match.range, in: clean) else { continue }
            var candidate = String(clean[swiftRange])
            while let last = candidate.last, ".,);]".contains(last) {
                candidate.removeLast()
            }
            if let url = URL(string: candidate), let host = url.host?.lowercased() {
                if host.contains("google.com")
                    || host.contains("claude.ai")
                    || host.contains("anthropic.com")
                    || host.contains("openai.com")
                    || host.contains("chatgpt.com") {
                    return url
                }
            }
        }
        return nil
    }

    /// Extracts an optional device authorization code like `ABCD-12345` from `codex login --device-auth`.
    public static func extractDeviceCode(from rawText: String) -> String? {
        let clean = stripANSI(rawText)
        let pattern = #"\b[A-Z0-9]{4}-[A-Z0-9]{4,6}\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let nsRange = NSRange(clean.startIndex..<clean.endIndex, in: clean)
        guard let match = regex.firstMatch(in: clean, options: [], range: nsRange),
              let swiftRange = Range(match.range, in: clean) else {
            return nil
        }
        return String(clean[swiftRange])
    }
}

public struct CLILoginCommandSpec: Equatable, Sendable {
    public let executablePath: String
    public let arguments: [String]
    public let environmentOverrides: [String: String]
    public let workingDirectory: String
    public let usesPTY: Bool
    public let autoOpenBrowserInApp: Bool
    public let acceptsCodeInput: Bool

    public init(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String],
        workingDirectory: String,
        usesPTY: Bool,
        autoOpenBrowserInApp: Bool,
        acceptsCodeInput: Bool
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.environmentOverrides = environmentOverrides
        self.workingDirectory = workingDirectory
        self.usesPTY = usesPTY
        self.autoOpenBrowserInApp = autoOpenBrowserInApp
        self.acceptsCodeInput = acceptsCodeInput
    }

    public static func resolve(
        for account: AccountIdentity,
        proxyMode: ProxyMode = .custom,
        proxyURL: String? = nil,
        fileAccess: FileAccessing = LocalFileAccessor(),
        environment: EnvironmentReading = ProcessEnvironmentReader(),
        systemProxyResolver: () -> String? = ProxyConfiguration.systemProxyURL
    ) -> CLILoginCommandSpec? {
        let isolatedPath: String?
        switch account.source {
        case .systemDefault:
            isolatedPath = nil
        case .isolatedProfile(let path):
            isolatedPath = fileAccess.expandPath(path)
        case .appKeychain, .externalSwitcher:
            return nil
        }

        let workDir = isolatedPath ?? FileManager.default.temporaryDirectory.path
        let proxyEnv = ProxyConfiguration.environmentOverrides(
            mode: proxyMode,
            customProxyURL: proxyURL,
            systemProxyResolver: systemProxyResolver
        )

        switch account.provider {
        case .antigravity:
            let provider = AntigravityProvider(fileAccess: fileAccess, environment: environment)
            guard let cli = provider.resolveCLIPath() else { return nil }
            let targetHome = isolatedPath ?? AntigravityProvider.managedProfilePath(
                for: account.id,
                environment: environment,
                fileAccess: fileAccess
            )
            var env = proxyEnv
            for key in AntigravityProvider.scrubbedInheritedEnvironmentKeys {
                env[key] = ""
            }
            env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
            // Always isolate Antigravity logins into a Tide-owned HOME directory with file storage so
            // external `agy` callers running in Keychain mode cannot overwrite or delete Tide's token.
            env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
            env["HOME"] = targetHome
            return CLILoginCommandSpec(
                executablePath: cli,
                arguments: ["login", "--no-browser"],
                environmentOverrides: env,
                workingDirectory: targetHome,
                usesPTY: false,
                autoOpenBrowserInApp: true,
                acceptsCodeInput: true
            )

        case .claude:
            guard let cli = resolveBinary(
                names: ["claude"],
                envOverride: "CLAUDE_CLI_PATH",
                fileAccess: fileAccess,
                environment: environment
            ) else { return nil }
            var env = proxyEnv
            if let isolatedPath {
                env["CLAUDE_CONFIG_DIR"] = isolatedPath
            }
            return CLILoginCommandSpec(
                executablePath: cli,
                arguments: ["auth", "login", "--claudeai"],
                environmentOverrides: env,
                workingDirectory: workDir,
                usesPTY: true,
                autoOpenBrowserInApp: false,
                acceptsCodeInput: true
            )

        case .codex:
            guard let cli = resolveBinary(
                names: ["codex"],
                envOverride: "CODEX_CLI_PATH",
                fileAccess: fileAccess,
                environment: environment
            ) else { return nil }
            var env = proxyEnv
            if let isolatedPath {
                env["CODEX_HOME"] = isolatedPath
            }
            return CLILoginCommandSpec(
                executablePath: cli,
                arguments: ["login"],
                environmentOverrides: env,
                workingDirectory: workDir,
                usesPTY: true,
                autoOpenBrowserInApp: false,
                acceptsCodeInput: false
            )
        }
    }

    private static func resolveBinary(
        names: [String],
        envOverride: String,
        fileAccess: FileAccessing,
        environment: EnvironmentReading
    ) -> String? {
        if let override = environment.value(for: envOverride)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return fileAccess.isExecutableFile(atPath: override) ? fileAccess.expandPath(override) : nil
        }

        let searchDirs = [
            "~/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "~/.npm-global/bin"
        ]
        for dir in searchDirs {
            for name in names {
                let candidate = "\(dir)/\(name)"
                if fileAccess.isExecutableFile(atPath: candidate) {
                    return fileAccess.expandPath(candidate)
                }
            }
        }
        return nil
    }
}

public enum CLILoginEvent: Equatable, Sendable {
    case authURL(URL, deviceCode: String?)
    case completed
    case failed(String)
}

private final class LockedLoginOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var combined = ""
    private var emittedURL: URL?

    func appendAndExtract(_ chunk: String) -> CLILoginEvent? {
        lock.withLock {
            combined.append(chunk)
            if emittedURL == nil, let url = CLILoginOutputParser.extractAuthURL(from: combined) {
                emittedURL = url
                let deviceCode = CLILoginOutputParser.extractDeviceCode(from: combined)
                return .authURL(url, deviceCode: deviceCode)
            }
            return nil
        }
    }

    func snapshotOutput() -> String {
        lock.withLock { CLILoginOutputParser.stripANSI(combined) }
    }
}

/// Drives an interactive official CLI login subprocess (`agy` / `claude` / `codex`) without spawning a terminal app.
public final class CLILoginSession: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var writeHandle: FileHandle?
    private var ptyMasterFD: Int32 = -1
    private var cancelled = false

    public init() {}

    public func start(
        spec: CLILoginCommandSpec,
        onEvent: @escaping @Sendable (CLILoginEvent) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runSession(spec: spec, onEvent: onEvent)
        }
    }

    public func submitCode(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let payload = Data((trimmed + "\n").utf8)

        return lock.withLock {
            if let handle = writeHandle {
                do {
                    try handle.write(contentsOf: payload)
                    return true
                } catch {
                    return false
                }
            }
            if ptyMasterFD >= 0 {
                let written = payload.withUnsafeBytes { rawBuf -> Int in
                    guard let base = rawBuf.baseAddress else { return -1 }
                    return Darwin.write(ptyMasterFD, base, payload.count)
                }
                return written > 0
            }
            return false
        }
    }

    public func cancel() {
        let proc: Process? = lock.withLock {
            cancelled = true
            if let handle = writeHandle {
                try? handle.close()
                writeHandle = nil
            }
            if ptyMasterFD >= 0 {
                Darwin.close(ptyMasterFD)
                ptyMasterFD = -1
            }
            return process
        }
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    private func runSession(
        spec: CLILoginCommandSpec,
        onEvent: @escaping @Sendable (CLILoginEvent) -> Void
    ) {
        try? FileManager.default.createDirectory(
            atPath: spec.workingDirectory,
            withIntermediateDirectories: true
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: spec.executablePath)
        process.arguments = spec.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: spec.workingDirectory)

        var env = ProcessInfo.processInfo.environment
        // Ensure standard user binary paths are visible when launched from Finder/DMG.
        let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existingPath = env["PATH"], !existingPath.isEmpty {
            env["PATH"] = existingPath
        } else {
            env["PATH"] = defaultPath
        }
        for (k, v) in spec.environmentOverrides {
            env[k] = v
        }
        process.environment = env

        if spec.usesPTY {
            runWithPTY(process: process, onEvent: onEvent)
        } else {
            runWithPipes(process: process, onEvent: onEvent)
        }
    }

    private func runWithPipes(
        process: Process,
        onEvent: @escaping @Sendable (CLILoginEvent) -> Void
    ) {
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        lock.withLock {
            self.process = process
            self.writeHandle = stdinPipe.fileHandleForWriting
        }

        do {
            try process.run()
        } catch {
            onEvent(.failed("无法启动登录进程：\(error.localizedDescription)"))
            return
        }

        let outputState = LockedLoginOutput()
        let group = DispatchGroup()

        for reader in [stdoutPipe.fileHandleForReading, stderrPipe.fileHandleForReading] {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                while true {
                    let data = reader.availableData
                    if data.isEmpty { break }
                    if let chunk = String(data: data, encoding: .utf8),
                       let event = outputState.appendAndExtract(chunk) {
                        onEvent(event)
                    }
                }
                group.leave()
            }
        }

        process.waitUntilExit()
        group.wait()

        let wasCancelled: Bool = lock.withLock {
            if let handle = self.writeHandle {
                try? handle.close()
                self.writeHandle = nil
            }
            self.process = nil
            return self.cancelled
        }
        guard !wasCancelled else { return }

        if process.terminationStatus == 0 {
            onEvent(.completed)
        } else {
            onEvent(.failed(Self.summarizeFailure(exitCode: process.terminationStatus, output: outputState.snapshotOutput())))
        }
    }

    private func runWithPTY(
        process: Process,
        onEvent: @escaping @Sendable (CLILoginEvent) -> Void
    ) {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        guard openpty(&masterFD, &slaveFD, nil, nil, nil) == 0 else {
            runWithPipes(process: process, onEvent: onEvent)
            return
        }

        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        lock.withLock {
            self.process = process
            self.ptyMasterFD = masterFD
        }

        do {
            try process.run()
        } catch {
            lock.withLock {
                if self.ptyMasterFD >= 0 {
                    Darwin.close(self.ptyMasterFD)
                    self.ptyMasterFD = -1
                }
            }
            onEvent(.failed("无法启动登录进程：\(error.localizedDescription)"))
            return
        }

        // Close slave in parent so master receives EOF when child exits.
        try? slaveHandle.close()

        var combined = ""
        var emittedURL: URL?
        var readBuffer = [UInt8](repeating: 0, count: 4096)

        while true {
            let count = Darwin.read(masterFD, &readBuffer, readBuffer.count)
            if count <= 0 {
                break
            }
            let data = Data(readBuffer[0..<count])
            if let chunk = String(data: data, encoding: .utf8) {
                combined.append(chunk)
                if emittedURL == nil, let url = CLILoginOutputParser.extractAuthURL(from: combined) {
                    emittedURL = url
                    let deviceCode = CLILoginOutputParser.extractDeviceCode(from: combined)
                    onEvent(.authURL(url, deviceCode: deviceCode))
                }
            }
        }

        process.waitUntilExit()

        let wasCancelled: Bool = lock.withLock {
            if self.ptyMasterFD >= 0 {
                Darwin.close(self.ptyMasterFD)
                self.ptyMasterFD = -1
            }
            self.process = nil
            return self.cancelled
        }
        guard !wasCancelled else { return }

        if process.terminationStatus == 0 {
            onEvent(.completed)
        } else {
            let clean = CLILoginOutputParser.stripANSI(combined)
            onEvent(.failed(Self.summarizeFailure(exitCode: process.terminationStatus, output: clean)))
        }
    }

    public static func summarizeFailure(exitCode: Int32, output: String) -> String {
        let nonURLLines = output
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("https://accounts.google.com/")
                    && !line.hasPrefix("https://claude.ai/")
                    && !line.hasPrefix("https://auth.openai.com/")
            }

        let errorLines = nonURLLines.filter { line in
            let l = line.lowercased()
            return l.hasPrefix("error:") || l.contains("failed") || l.contains("invalid") || l.contains("mismatch") || l.contains("eof")
        }
        let diagnosticText = (errorLines.isEmpty ? nonURLLines : errorLines).joined(separator: "\n")
        let lower = diagnosticText.lowercased()
        let rawDetail = sanitizeDetail(errorLines.last ?? nonURLLines.last)

        let summary: String
        if lower.contains("state mismatch") {
            summary = "回调链接与本次会话不匹配，请粘贴当前页面显示的验证码或点击「重试」。"
        } else if lower.contains("invalid_grant") || lower.contains("malformed auth code") || (lower.contains("invalid") && lower.contains("code")) {
            summary = "验证码无效或已过期，请点击「重试」获取新链接。"
        } else if lower.contains("address already in use") || lower.contains("1455") {
            summary = "本地回调端口 1455 被占用，请关闭其他正在登录的 Codex 进程后重试。"
        } else if lower.contains("eof") || lower.contains("timeout") || lower.contains("timed out") || lower.contains("connection") || lower.contains("tls") {
            summary = "登录网络连接中断，可在下方或「网络与隐私」中配置代理（如 http://127.0.0.1:7890）后重试。"
        } else {
            summary = "登录未完成（exit \(exitCode)），请重试。"
        }

        if let rawDetail, !rawDetail.isEmpty {
            return "\(summary)\n详情：\(rawDetail)"
        }
        return summary
    }

    private static func sanitizeDetail(_ line: String?) -> String? {
        guard var text = line?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        // Strip query parameters from any URLs so OAuth codes/states never appear in error text.
        if let regex = try? NSRegularExpression(pattern: #"(https?://[^\s"']+?)\?[^\s"']+"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1?...")
        }
        if text.count > 160 {
            text = String(text.prefix(160)) + "…"
        }
        return text
    }
}

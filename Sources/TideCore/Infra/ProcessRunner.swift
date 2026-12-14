import Foundation

public struct ProcessResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol ProcessRunning: Sendable {
    func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String],
        timeout: TimeInterval
    ) async throws -> ProcessResult
}

public extension ProcessRunning {
    func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String] = [:],
        timeout: TimeInterval = 8.0
    ) async throws -> ProcessResult {
        try await run(
            executablePath: executablePath,
            arguments: arguments,
            environmentOverrides: environmentOverrides,
            timeout: timeout
        )
    }
}

private final class LockedDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func set(_ data: Data) {
        lock.lock()
        storage = data
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

public struct LocalProcessRunner: ProcessRunning {
    public init() {}

    public func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String],
        timeout: TimeInterval
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                process.standardInput = FileHandle.nullDevice

                var env = ProcessInfo.processInfo.environment
                for (k, v) in environmentOverrides {
                    env[k] = v
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let lock = NSLock()
                var finished = false
                var timedOut = false

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    lock.lock()
                    let shouldKill = !finished
                    if shouldKill {
                        timedOut = true
                    }
                    lock.unlock()
                    if shouldKill, process.isRunning {
                        process.terminate()
                    }
                }

                do {
                    try process.run()
                } catch {
                    timer.cancel()
                    continuation.resume(throwing: ProviderFailure(.transient, "Failed to launch \(executablePath): \(error.localizedDescription)"))
                    return
                }

                timer.resume()

                // Read stdout/stderr concurrently to avoid pipe buffer deadlock.
                let group = DispatchGroup()
                let outBox = LockedDataBox()
                let errBox = LockedDataBox()

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    outBox.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errBox.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()
                timer.cancel()

                lock.lock()
                finished = true
                let didTimeout = timedOut
                lock.unlock()

                if didTimeout {
                    continuation.resume(throwing: ProviderFailure(.transient, "命令执行超时（\(Int(timeout))s），请重试"))
                    return
                }

                let stdout = String(data: outBox.get(), encoding: .utf8) ?? ""
                let stderr = String(data: errBox.get(), encoding: .utf8) ?? ""
                continuation.resume(returning: ProcessResult(
                    exitCode: process.terminationStatus,
                    stdout: stdout,
                    stderr: stderr
                ))
            }
        }
    }
}

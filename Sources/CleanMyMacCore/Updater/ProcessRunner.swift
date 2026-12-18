import Foundation

public struct ProcessOutput: Sendable, Hashable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public var stdoutString: String {
        String(decoding: stdout, as: UTF8.self)
    }

    public var stderrString: String {
        String(decoding: stderr, as: UTF8.self)
    }
}

public enum ProcessRunnerError: Error, LocalizedError, Sendable {
    case timedOut(String)
    case nonZeroExit(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .timedOut(let cmd): return "Tempo esgotado ao executar \(cmd)."
        case .nonZeroExit(let code, let msg):
            return msg.isEmpty ? "Comando retornou código \(code)." : msg
        }
    }
}

public enum ProcessRunner {
    public static func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeoutSeconds: Double = 60
    ) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                // Ensure Homebrew/mas PATHs are always discoverable when launched from Finder (.app)
                let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                if let current = env["PATH"], !current.isEmpty {
                    env["PATH"] = extraPath + ":" + current
                } else {
                    env["PATH"] = extraPath
                }
                if let custom = environment {
                    for (k, v) in custom { env[k] = v }
                }
                process.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
                let timedOutFlag = LockedFlag()
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    if process.isRunning {
                        timedOutFlag.set()
                        process.terminate()
                    }
                }
                timer.resume()

                // Read pipes concurrently to prevent deadlock when output > 64KB
                let group = DispatchGroup()
                let outBox = LockedData()
                let errBox = LockedData()

                group.enter()
                DispatchQueue.global().async {
                    outBox.set(outPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
                group.enter()
                DispatchQueue.global().async {
                    errBox.set(errPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()
                timer.cancel()

                if timedOutFlag.isSet() {
                    continuation.resume(throwing: ProcessRunnerError.timedOut(executablePath))
                    return
                }

                continuation.resume(
                    returning: ProcessOutput(
                        exitCode: process.terminationStatus,
                        stdout: outBox.get(),
                        stderr: errBox.get()
                    )
                )
            }
        }
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.withLock { flag = true } }
    func isSet() -> Bool { lock.withLock { flag } }
}

private final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func set(_ value: Data) { lock.withLock { data = value } }
    func get() -> Data { lock.withLock { data } }
}

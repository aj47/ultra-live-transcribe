import Foundation

/// Persistent headless pi RPC client. Pi owns provider/model configuration.
public actor PiAgentProcess {
    public enum AgentError: Error, LocalizedError, Sendable {
        case executableNotFound
        case notRunning
        case busy
        case timeout
        case exited(Int32)
        case invalidOutput

        public var errorDescription: String? {
            switch self {
            case .executableNotFound: "The pi CLI was not found in the configured executable locations."
            case .notRunning: "The pi co-host process is not running."
            case .busy: "The pi co-host is already processing a transcript."
            case .timeout: "The pi co-host timed out."
            case .exited(let code): "The pi co-host exited with code \(code)."
            case .invalidOutput: "The pi co-host returned no usable response."
            }
        }
    }

    private let executableCandidates = [
        "/Users/ajjoobandi/.bun/bin/pi",
        "/opt/homebrew/bin/pi",
        "/usr/local/bin/pi"
    ]
    private var process: Process?
    private var inputPipe: Pipe?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var input: FileHandle?
    private var outputTask: Task<Void, Never>?
    private var pending: CheckedContinuation<String, Error>?
    private var responseText = ""
    private var outputBuffer = ""

    private func log(_ message: String) {
        let line = "[\(Date())] \(message)\n"
        if let data = line.data(using: .utf8), let handle = FileHandle(forWritingAtPath: "/tmp/ultra-pi.log") {
            handle.seekToEndOfFile(); handle.write(data); handle.closeFile()
        } else { try? line.write(toFile: "/tmp/ultra-pi.log", atomically: true, encoding: .utf8) }
    }

    public init() {}

    public func stop() {
        pending?.resume(throwing: AgentError.notRunning)
        pending = nil
        outputTask?.cancel()
        outputTask = nil
        input?.closeFile()
        input = nil
        inputPipe = nil
        outputPipe = nil
        errorPipe = nil
        process?.terminate()
        process = nil
        responseText = ""
        outputBuffer = ""
    }

    public func complete(_ prompt: String, timeout: Duration = .seconds(45)) async throws -> String {
        if pending != nil { throw AgentError.busy }
        try ensureRunning()
        guard let input else { throw AgentError.notRunning }
        let request = try JSONSerialization.data(withJSONObject: [
            "type": "prompt", "message": prompt
        ])
        responseText = ""

        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            input.write(request)
            input.write(Data([0x0A]))
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                await self?.timeoutPending()
            }
        }
    }

    private func timeoutPending() {
        guard let pending else { return }
        self.pending = nil
        pending.resume(throwing: AgentError.timeout)
    }

    private func ensureRunning() throws {
        if process?.isRunning == true { return }
        guard let path = executableCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw AgentError.executableNotFound
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["--mode", "rpc", "--no-session", "--no-tools", "--provider", "local-router", "--model", "cheapseek"]
        p.currentDirectoryURL = URL(fileURLWithPath: "/tmp")
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = stderr
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/Users/ajjoobandi/.bun/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        environment["HOME"] = "/Users/ajjoobandi"
        environment["PI_CODING_AGENT_DIR"] = "/Users/ajjoobandi/.pi/agent"
        p.environment = environment
        try p.run()
        log("started pi pid=\(p.processIdentifier) cwd=/tmp")
        process = p
        inputPipe = stdin
        outputPipe = stdout
        errorPipe = stderr
        input = stdin.fileHandleForWriting
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            guard let text = String(data: data, encoding: .utf8) else { return }
            Task { [weak self] in await self?.consumeOutput(text) }
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
        p.terminationHandler = { [weak self] process in
            Task { await self?.processEnded(code: process.terminationStatus) }
        }
    }

    private func consumeOutput(_ text: String) {
        outputBuffer += text
        let lines = outputBuffer.split(separator: "\n", omittingEmptySubsequences: false)
        outputBuffer = lines.last.map(String.init) ?? ""
        for line in lines.dropLast() { consume(line: String(line)) }
    }

    private func consume(line: String) {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return }
        if type == "message_update",
           let update = object["assistantMessageEvent"] as? [String: Any],
           update["type"] as? String == "text_delta",
           let delta = update["delta"] as? String {
            responseText += delta
        } else if type == "message_end",
                  let message = object["message"] as? [String: Any],
                  message["role"] as? String == "assistant" {
            if let content = message["content"] as? [[String: Any]],
               let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String {
                responseText = text
            }
            let result = responseText
            responseText = ""
            pending?.resume(returning: result)
            pending = nil
        }
    }

    private func processEnded(code: Int32) {
        log("pi ended code=\(code)")
        if let pending {
            pending.resume(throwing: AgentError.exited(code))
            self.pending = nil
        }
        process = nil
        input = nil
        inputPipe = nil
        outputPipe = nil
        errorPipe = nil
        responseText = ""
        outputBuffer = ""
    }
}

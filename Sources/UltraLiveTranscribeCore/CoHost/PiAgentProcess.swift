import Foundation

/// Persistent headless pi RPC client. Pi owns provider/model configuration.
public actor PiAgentProcess {
    /// An image sent alongside a prompt, in pi's RPC `ImageContent` shape.
    public struct ImageAttachment: Sendable, Equatable {
        public let base64Data: String
        public let mimeType: String
        public let pixelWidth: Int
        public let pixelHeight: Int

        public init(base64Data: String, mimeType: String, pixelWidth: Int, pixelHeight: Int) {
            self.base64Data = base64Data
            self.mimeType = mimeType
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
        }

        var rpcPayload: [String: String] {
            ["type": "image", "data": base64Data, "mimeType": mimeType]
        }
    }

    public enum AgentError: Error, LocalizedError, Sendable {
        case executableNotFound
        case notRunning
        case busy
        case timeout
        case exited(Int32)
        case provider(String)
        case invalidOutput

        public var errorDescription: String? {
            switch self {
            case .executableNotFound: "The pi CLI was not found in the configured executable locations."
            case .notRunning: "The pi co-host process is not running."
            case .busy: "The pi co-host is already processing a transcript."
            case .timeout: "The pi co-host timed out."
            case .exited(let code): "The pi co-host exited with code \(code)."
            case .provider(let message): "The co-host provider returned an error: \(message)"
            case .invalidOutput: "The pi co-host returned no usable response."
            }
        }
    }

    private let executableCandidates = [
        "/Users/ajjoobandi/.bun/bin/pi",
        "/opt/homebrew/bin/pi",
        "/usr/local/bin/pi"
    ]
    private var model: String
    private let systemPrompt: String
    private var process: Process?
    private var inputPipe: Pipe?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var input: FileHandle?
    private var outputTask: Task<Void, Never>?
    private var pending: CheckedContinuation<String, Error>?
    private var pendingRequestID: UUID?
    private var requestTimeoutTask: Task<Void, Never>?
    private var pendingReset: CheckedContinuation<Void, Never>?
    private var resetTimeoutTask: Task<Void, Never>?
    private var responseText = ""
    private var outputBuffer = ""

    public init(model: String = CoHostConfig.defaultModel, systemPrompt: String = "") {
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? CoHostConfig.defaultModel
            : model
        self.systemPrompt = systemPrompt
    }

    private func log(_ message: String) {
        let line = "[\(Date())] \(message)\n"
        if let data = line.data(using: .utf8), let handle = FileHandle(forWritingAtPath: "/tmp/ultra-pi.log") {
            handle.seekToEndOfFile(); handle.write(data); handle.closeFile()
        } else { try? line.write(toFile: "/tmp/ultra-pi.log", atomically: true, encoding: .utf8) }
    }

    public func stop() {
        pending?.resume(throwing: AgentError.notRunning)
        pending = nil
        pendingRequestID = nil
        requestTimeoutTask?.cancel()
        requestTimeoutTask = nil
        completeReset()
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

    public func updateModel(_ newModel: String) {
        let normalized = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized != model else { return }
        model = normalized
        stop()
    }

    /// Clears the in-process conversation while keeping pi (and its system
    /// prompt) alive. The co-host uses this to drop stale screenshots instead of
    /// letting one image per interval accumulate in the context window.
    ///
    /// Waits for pi's acknowledgement: a prompt written immediately after
    /// `new_session` is discarded while pi swaps sessions, which would strand
    /// the request until it times out.
    public func resetConversation(timeout: Duration = .seconds(5)) async {
        guard process?.isRunning == true, pending == nil, pendingReset == nil, let input else { return }
        guard let request = try? JSONSerialization.data(
            withJSONObject: ["type": "new_session"]
        ) else { return }
        await withCheckedContinuation { continuation in
            pendingReset = continuation
            input.write(request)
            input.write(Data([0x0A]))
            resetTimeoutTask = Task { [weak self] in
                do { try await Task.sleep(for: timeout) } catch { return }
                guard !Task.isCancelled else { return }
                await self?.completeReset()
            }
        }
    }

    private func completeReset() {
        guard let pendingReset else { return }
        self.pendingReset = nil
        resetTimeoutTask?.cancel()
        resetTimeoutTask = nil
        pendingReset.resume()
    }

    public func complete(
        _ prompt: String,
        images: [ImageAttachment] = [],
        timeout: Duration = .seconds(45)
    ) async throws -> String {
        if pending != nil { throw AgentError.busy }
        try ensureRunning()
        guard let input else { throw AgentError.notRunning }
        var payload: [String: Any] = ["type": "prompt", "message": prompt]
        if !images.isEmpty {
            payload["images"] = images.map(\.rpcPayload)
        }
        let request = try JSONSerialization.data(withJSONObject: payload)
        let requestID = UUID()
        responseText = ""

        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            pendingRequestID = requestID
            input.write(request)
            input.write(Data([0x0A]))
            requestTimeoutTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                await self?.timeoutPending(requestID: requestID)
            }
        }
    }

    private func timeoutPending(requestID: UUID) {
        guard requestID == pendingRequestID, let pending else { return }
        self.pending = nil
        pendingRequestID = nil
        requestTimeoutTask = nil
        responseText = ""
        pending.resume(throwing: AgentError.timeout)
    }

    private func resolvePending(with text: String) {
        guard let pending else { return }
        self.pending = nil
        pendingRequestID = nil
        requestTimeoutTask?.cancel()
        requestTimeoutTask = nil
        responseText = ""
        pending.resume(returning: text)
    }

    private var exaExtensionPath: String? {
        if let configured = ProcessInfo.processInfo.environment["ULTRA_EXA_PI_EXTENSION"],
           FileManager.default.isReadableFile(atPath: configured) {
            return configured
        }
        return Bundle.main.path(
            forResource: "UltraLiveTranscribeExaSearchExtension",
            ofType: "ts"
        )
    }

    private func ensureRunning() throws {
        if process?.isRunning == true { return }
        guard let path = executableCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw AgentError.executableNotFound
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        var arguments = ["--mode", "rpc", "--no-session", "--no-context-files"]
        if !systemPrompt.isEmpty {
            arguments += ["--system-prompt", systemPrompt]
        }
        if let exaExtensionPath {
            // Keep the co-host sandboxed to the explicit Exa search extension.
            // In particular, do not expose Pi's shell or file mutation tools.
            arguments += [
                "--no-builtin-tools",
                "--no-extensions",
                "--extension", exaExtensionPath,
                "--no-skills",
                "--no-prompt-templates",
                "--no-themes",
            ]
        } else {
            // Unit-test and source-checkout fallback when the app resource is absent.
            arguments += ["--no-tools"]
        }
        arguments += ["--provider", "local-router", "--model", model]
        p.arguments = arguments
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
        environment["PI_CACHE_RETENTION"] = "long"
        p.environment = environment
        try p.run()
        log("started pi pid=\(p.processIdentifier) model=\(model) cacheRetention=long systemPrompt=\(!systemPrompt.isEmpty)")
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
            logUsage(message)
            let content = message["content"] as? [[String: Any]] ?? []
            let containsToolCall = content.contains {
                ($0["type"] as? String) == "toolCall"
            }
            // A tool-enabled Pi turn first ends the assistant tool-call message,
            // then runs the tool, then emits a second assistant message with the
            // final answer. Only the latter can complete this request.
            if containsToolCall || (message["stopReason"] as? String) == "toolUse" {
                responseText = ""
                return
            }
            if (message["stopReason"] as? String) == "error" {
                let detail = (message["errorMessage"] as? String) ?? "unknown provider error"
                failPending(with: AgentError.provider(detail))
                return
            }
            guard let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String else {
                return
            }
            resolvePending(with: text)
        } else if type == "tool_execution_start",
                  let toolName = object["toolName"] as? String {
            log("tool started \(toolName)")
        } else if type == "response", object["command"] as? String == "new_session" {
            completeReset()
        }
    }

    private func logUsage(_ message: [String: Any]) {
        let usage = message["usage"] as? [String: Any] ?? [:]
        let input = usage["input"] as? NSNumber
        let cacheRead = usage["cacheRead"] as? NSNumber
        let cacheWrite = usage["cacheWrite"] as? NSNumber
        let responseModel = message["responseModel"] as? String ?? message["model"] as? String ?? model
        log("turn model=\(responseModel) input=\(input?.intValue ?? 0) cacheRead=\(cacheRead?.intValue ?? 0) cacheWrite=\(cacheWrite?.intValue ?? 0)")
    }

    private func failPending(with error: Error) {
        guard let pending else { return }
        self.pending = nil
        pendingRequestID = nil
        requestTimeoutTask?.cancel()
        requestTimeoutTask = nil
        responseText = ""
        pending.resume(throwing: error)
    }

    private func processEnded(code: Int32) {
        log("pi ended code=\(code)")
        if let pending {
            pending.resume(throwing: AgentError.exited(code))
            self.pending = nil
        }
        pendingRequestID = nil
        requestTimeoutTask?.cancel()
        requestTimeoutTask = nil
        completeReset()
        process = nil
        input = nil
        inputPipe = nil
        outputPipe = nil
        errorPipe = nil
        responseText = ""
        outputBuffer = ""
    }
}

import Foundation

/// Runs a bounded transcript analysis through the user's configured pi agent.
public actor CoHostAgent {
    public private(set) var latestSnapshot: CoHostSnapshot?

    private var config: CoHostConfig
    private let pi: PiAgentProcess
    private var timerTask: Task<Void, Never>?
    private var lastAnalyzedLength = 0
    private var analysisInFlight = false
    private var lastAnalysisStartedAt: Date?
    private var transcriptProvider: (@Sendable () -> String)?
    private var onSnapshot: (@Sendable (CoHostSnapshot) -> Void)?

    private func log(_ text: String) {
        let line = "[\(Date())] \(text)\n"
        if let handle = FileHandle(forWritingAtPath: "/tmp/ultra-cohost.log") {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); handle.closeFile()
        } else { try? line.write(toFile: "/tmp/ultra-cohost.log", atomically: true, encoding: .utf8) }
    }

    private static let promptPrefix = """
    You are a sharp, curious co-host for a live stream. Analyze the transcript below.
    Respond with ONLY one valid JSON object, no markdown and no explanation:
    {"topic":"one short sentence","summary":"two concise sentences","question":"one engaging question or comment to say aloud as co-host"}
    Be natural, concise, audience-aware, and do not invent facts.
    You may use web_search_exa when the transcript contains a current, unfamiliar,
    or fact-sensitive topic and a search would materially improve accuracy. Search
    at most once for an analysis, never search just to pad the response, and do not
    mention the tool or search process in the final JSON.

    """

    public init(config: CoHostConfig) {
        self.config = config
        self.pi = PiAgentProcess(model: config.model, systemPrompt: Self.promptPrefix)
    }

    public func start(onSnapshot: @escaping @Sendable (CoHostSnapshot) -> Void) {
        log("start enabled=\(config.enabled) interval=\(config.intervalSeconds)")
        self.onSnapshot = onSnapshot
        guard config.enabled else { return }
        // Run immediately once, then continue on the configured cadence. This avoids
        // waiting for a full interval after the app has already accumulated speech.
        Task { [weak self] in await self?.runAnalysis() }
        scheduleTimer()
    }

    public func stop() {
        timerTask?.cancel()
        timerTask = nil
        lastAnalyzedLength = 0
        lastAnalysisStartedAt = nil
        Task { await pi.stop() }
    }

    public func updateConfig(_ newConfig: CoHostConfig) {
        let wasEnabled = config.enabled
        let modelChanged = newConfig.model != config.model
        config = newConfig
        if modelChanged {
            Task { await pi.updateModel(newConfig.model) }
        }
        if newConfig.enabled {
            scheduleTimer()
            if !wasEnabled {
                Task { [weak self] in await self?.runAnalysis() }
            }
        } else {
            stop()
        }
    }

    public func setTranscriptProvider(_ provider: @escaping @Sendable () -> String) {
        transcriptProvider = provider
    }

    /// Requests an analysis without waiting for the periodic timer.
    public func analyzeNow() async {
        log("analyzeNow")
        await runAnalysis()
    }

    private func scheduleTimer() {
        timerTask?.cancel()
        let interval = max(CoHostConfig.intervalRange.lowerBound, config.intervalSeconds)
        timerTask = Task { [weak self] in
            // Analyze promptly once transcript input exists; subsequent runs use the configured interval.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { return }
                await self?.runAnalysis()
            }
        }
    }

    private func runAnalysis() async {
        if analysisInFlight { return }
        guard config.enabled, let provider = transcriptProvider else { log("skipped enabled=\(config.enabled) provider=\(transcriptProvider != nil)"); return }
        let minimumGap = max(CoHostConfig.intervalRange.lowerBound, config.intervalSeconds)
        if let lastAnalysisStartedAt,
           Date().timeIntervalSince(lastAnalysisStartedAt) < minimumGap {
            return
        }

        analysisInFlight = true
        defer { analysisInFlight = false }

        let fullText = provider()
        // A clear, stop/start, or bounded-history rollover can make the current
        // transcript shorter than the previous cursor. Start a fresh analysis
        // window instead of waiting for the new text to exceed the old length.
        if fullText.count < lastAnalyzedLength { lastAnalyzedLength = 0 }
        guard fullText.count > lastAnalyzedLength else { log("no new text chars=\(fullText.count) last=\(lastAnalyzedLength)"); return }
        lastAnalysisStartedAt = Date()
        log("analysis starting chars=\(fullText.count)")
        let startOffset = max(0, lastAnalyzedLength - 400)
        let start = fullText.index(fullText.startIndex, offsetBy: min(startOffset, fullText.count))
        let prompt = "Transcript:\n" + fullText[start...]
        do {
            let raw = try await pi.complete(prompt)
            let snapshot = try parseSnapshot(raw)
            log("analysis succeeded")
            lastAnalyzedLength = fullText.count
            latestSnapshot = snapshot
            onSnapshot?(snapshot)
        } catch {
            log("analysis failed: \(error.localizedDescription)")
            // Keep the cursor unchanged so the next interval retries.
        }
    }

    private func parseSnapshot(_ raw: String) throws -> CoHostSnapshot {
        guard let open = raw.firstIndex(of: "{"), let close = raw.lastIndex(of: "}") else {
            throw PiAgentProcess.AgentError.invalidOutput
        }
        let text = String(raw[open...close])
        struct Raw: Decodable { let topic: String; let summary: String; let question: String }
        let value = try JSONDecoder().decode(Raw.self, from: Data(text.utf8))
        return CoHostSnapshot(topic: value.topic, summary: value.summary, question: value.question)
    }
}

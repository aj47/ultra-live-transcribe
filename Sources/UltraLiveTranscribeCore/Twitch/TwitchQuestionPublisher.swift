import Foundation

/// Latest-question-only queue used to protect Twitch chat from co-host bursts.
///
/// The production app constructs this with
/// the co-host analysis interval. New questions
/// replace an older queued question while the cooldown is active.
public actor TwitchQuestionPublisher {
    public typealias Sender = @Sendable (String) async throws -> Void
    public typealias StatusHandler = @Sendable (TwitchPublisherStatus) -> Void

    private struct PendingQuestion: Sendable {
        let id: String
        let text: String
    }

    private var cooldownSeconds: TimeInterval
    private let clock = ContinuousClock()
    private var sender: Sender?
    private var statusHandler: StatusHandler?
    private var enabled = false
    private var pendingQuestion: PendingQuestion?
    private var sending = false
    private var nextAllowedAt: Date?
    private var lastSentAt: Date?
    private var lastError: String?
    private var nextAllowedInstant: ContinuousClock.Instant?
    private var pumpTask: Task<Void, Never>?
    private var seenQuestionIDs: [String] = []

    public init(cooldownSeconds: TimeInterval = TwitchChatConfig.questionCooldownSeconds) {
        self.cooldownSeconds = max(0, cooldownSeconds)
    }

    /// Keeps Twitch posting on the same cadence as co-host analysis.
    public func setCooldown(seconds: TimeInterval) {
        cooldownSeconds = max(0, seconds)

        if !sending, let lastSentAt {
            let nextDate = lastSentAt.addingTimeInterval(cooldownSeconds)
            nextAllowedAt = nextDate
            let remaining = max(0, nextDate.timeIntervalSinceNow)
            nextAllowedInstant = clock.now.advanced(by: .seconds(remaining))
            pumpTask?.cancel()
            pumpTask = nil
            if pendingQuestion != nil, enabled, sender != nil {
                startPumpIfNeeded()
            }
        }
        emitStatus()
    }

    public func setSender(_ sender: Sender?) {
        self.sender = sender
        if sender == nil {
            pendingQuestion = nil
            pumpTask?.cancel()
            pumpTask = nil
            sending = false
            nextAllowedAt = nil
            nextAllowedInstant = nil
        }
        emitStatus()
        if sender != nil, enabled, pendingQuestion != nil { startPumpIfNeeded() }
    }

    public func setStatusHandler(_ handler: StatusHandler?) {
        statusHandler = handler
        handler?(status())
    }

    public func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if !enabled {
            pendingQuestion = nil
            pumpTask?.cancel()
            pumpTask = nil
            sending = false
            nextAllowedAt = nil
            nextAllowedInstant = nil
        } else if pendingQuestion != nil, sender != nil {
            startPumpIfNeeded()
        }
        emitStatus()
    }

    public func enqueue(question: String, questionID: String = UUID().uuidString) {
        guard enabled, sender != nil else { return }
        guard let text = Self.normalizedQuestion(question) else { return }
        guard !seenQuestionIDs.contains(questionID) else { return }

        seenQuestionIDs.append(questionID)
        if seenQuestionIDs.count > 128 { seenQuestionIDs.removeFirst(seenQuestionIDs.count - 128) }
        pendingQuestion = PendingQuestion(id: questionID, text: text)
        emitStatus()
        startPumpIfNeeded()
    }

    public func status() -> TwitchPublisherStatus {
        TwitchPublisherStatus(
            isSending: sending,
            hasPendingQuestion: pendingQuestion != nil,
            lastSentAt: lastSentAt,
            nextAllowedAt: nextAllowedAt,
            lastError: lastError
        )
    }

    public func reset() {
        enabled = false
        sender = nil
        pendingQuestion = nil
        sending = false
        nextAllowedAt = nil
        nextAllowedInstant = nil
        lastSentAt = nil
        lastError = nil
        seenQuestionIDs.removeAll()
        pumpTask?.cancel()
        pumpTask = nil
        emitStatus()
    }

    private func startPumpIfNeeded() {
        guard pumpTask == nil else { return }
        pumpTask = Task { [weak self] in
            await self?.pump()
        }
    }

    private func pump() async {
        defer { pumpTask = nil }

        while !Task.isCancelled {
            guard enabled, let sender else { return }
            if let nextAllowedInstant {
                do {
                    try await clock.sleep(until: nextAllowedInstant)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, enabled, let pendingQuestion else { return }

            self.pendingQuestion = nil
            sending = true
            emitStatus()
            do {
                try await sender(pendingQuestion.text)
                let now = Date()
                lastSentAt = now
                lastError = nil
                nextAllowedAt = now.addingTimeInterval(cooldownSeconds)
                nextAllowedInstant = clock.now.advanced(by: .seconds(cooldownSeconds))
            } catch {
                // Keep the latest question for a safe retry, but gate retries by
                // the same cooldown so a transient Twitch error cannot spam chat.
                self.pendingQuestion = pendingQuestion
                lastError = error.localizedDescription
                let now = Date()
                nextAllowedAt = now.addingTimeInterval(cooldownSeconds)
                nextAllowedInstant = clock.now.advanced(by: .seconds(cooldownSeconds))
            }
            sending = false
            emitStatus()
        }
    }

    private func emitStatus() {
        statusHandler?(status())
    }

    private static func normalizedQuestion(_ question: String) -> String? {
        let collapsed = question
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= 500 { return collapsed }
        return String(collapsed.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import AppKit
import Combine
import Foundation
import os
import UltraLiveTranscribeCore

@MainActor
final class LevelMeterPresentationModel: ObservableObject {
    @Published private(set) var level: Float = 0

    func update(_ newLevel: Float) {
        let clamped = max(0, min(newLevel, 1))
        guard abs(clamped - level) >= 0.005 else { return }
        level = clamped
        DispatchQueue.main.async { WindowPerformanceTuner.enforce() }
    }
}

@MainActor
final class TranscriptPresentationModel: ObservableObject {
    private struct Snapshot: Equatable {
        var committed = ""
        var partial = ""
        var revision = 0
    }

    // Full history remains bounded at 64 KiB in the engine and is available to
    // Copy/OBS. Keeping a shorter rendered tail prevents repeated text layout
    // from competing with inference and OBS as a stream runs for hours.
    private static let visibleCharacterBudget = 2_000
    @Published private var snapshot = Snapshot()

    var committed: String { snapshot.committed }
    var partial: String { snapshot.partial }
    var revision: Int { snapshot.revision }

    var isEmpty: Bool { committed.isEmpty && partial.isEmpty }
    var accessibilityText: String {
        [committed, partial].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func update(committed fullCommitted: String, partial fullPartial: String) {
        let visiblePartial = Self.tail(fullPartial, limit: Self.visibleCharacterBudget)
        let visibleCommitted = Self.tail(
            fullCommitted,
            limit: max(1, Self.visibleCharacterBudget - visiblePartial.count)
        )
        guard visibleCommitted != snapshot.committed || visiblePartial != snapshot.partial else { return }
        snapshot = Snapshot(
            committed: visibleCommitted,
            partial: visiblePartial,
            revision: snapshot.revision &+ 1
        )
        DispatchQueue.main.async { WindowPerformanceTuner.enforce() }
    }

    private static func tail(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        var suffix = String(text.suffix(limit))
        if let boundary = suffix.firstIndex(where: \Character.isWhitespace) {
            suffix = String(suffix[suffix.index(after: boundary)...])
        }
        return "… " + suffix
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    private enum PreferenceKey {
        static let latencyPreset = "latencyPreset"
        static let overlayStyle = "overlayStyle"
        static let coHostConfig = "coHostConfig"
        static let coHostStyle = "coHostStyle"
        static let twitchChatConfig = "twitchChatConfig"
        static let avatarStyle = "avatarStyle"
        static let avatarSheetPath = "avatarSheetPath"
    }

    @Published private(set) var sources: [AudioSourceDescriptor] = []
    @Published var coHostConfig: CoHostConfig {
        didSet {
            if let data = try? JSONEncoder().encode(coHostConfig) {
                defaults.set(data, forKey: PreferenceKey.coHostConfig)
            }
            Task {
                await coHostAgent.updateConfig(coHostConfig)
                await twitchQuestionPublisher.setCooldown(seconds: coHostConfig.intervalSeconds)
            }
        }
    }
    @Published var coHostStyle: CoHostStyle {
        didSet {
            if let data = try? JSONEncoder().encode(coHostStyle) {
                defaults.set(data, forKey: PreferenceKey.coHostStyle)
            }
        }
    }
    @Published var twitchChatConfig: TwitchChatConfig {
        didSet {
            if let data = try? JSONEncoder().encode(twitchChatConfig) {
                defaults.set(data, forKey: PreferenceKey.twitchChatConfig)
                // Local development replaces and relaunches the bundle often.
                // Flush public connection metadata immediately so a quick
                // rebuild cannot lose the Client ID or destination channel.
                defaults.synchronize()
            }
            let destinationChanged = oldValue.clientID != twitchChatConfig.clientID
                || oldValue.channelLogin != twitchChatConfig.channelLogin
            if destinationChanged {
                twitchAuthorizationTask?.cancel()
                twitchAuthorizationTask = nil
                twitchTokens = nil
                twitchSender = nil
                twitchBroadcaster = nil
                twitchConnectionState = .disconnected
                Task { await twitchQuestionPublisher.reset() }
            }
            Task {
                await twitchQuestionPublisher.setEnabled(
                    twitchChatConfig.postQuestions && twitchConnectionState.isConnected
                )
            }
        }
    }
    @Published var avatarStyle: AvatarStyle {
        didSet {
            let style = avatarStyle.clamped
            if let data = try? JSONEncoder().encode(style) {
                defaults.set(data, forKey: PreferenceKey.avatarStyle)
            }
            overlayServer.publishAvatar(style)
        }
    }
    @Published private(set) var avatarSheetPath: String? {
        didSet {
            // An empty string records "no sheet, by choice", so clearing the
            // shipped one is not undone by the next launch.
            defaults.set(avatarSheetPath ?? "", forKey: PreferenceKey.avatarSheetPath)
            overlayServer.setAvatarSheetPath(avatarSheetPath)
        }
    }
    @Published private(set) var latestCoHostSnapshot: CoHostSnapshot?
    @Published private(set) var twitchConnectionState: TwitchConnectionState = .disconnected
    @Published private(set) var twitchPublisherStatus = TwitchPublisherStatus()
    @Published var selectedSourceID = "" {
        didSet {
            guard selectedSourceID != oldValue,
                  !demoMode,
                  !isApplyingDeviceDecision,
                  !selectedSourceID.isEmpty else { return }
            deviceSelectionStore.save(uid: selectedSourceID)
            missingPersistedDeviceUID = nil
        }
    }
    @Published var latencyPreset: LatencyPreset {
        didSet { defaults.set(latencyPreset.rawValue, forKey: PreferenceKey.latencyPreset) }
    }
    @Published var overlayStyle: OverlayStyle {
        didSet {
            let style = overlayStyle.clamped
            if let data = try? JSONEncoder().encode(style) {
                defaults.set(data, forKey: PreferenceKey.overlayStyle)
            }
            Task { [engine] in await engine.setOverlayStyle(style) }
        }
    }
    @Published private(set) var event: TranscriptEvent
    @Published private(set) var overlayOnline = false
    @Published private(set) var hasTranscript = false
    @Published private(set) var missingPersistedDeviceUID: String?
    @Published var showingError = false
    @Published private(set) var errorMessage = ""
    @Published private(set) var permissionRecoveryAvailable = false

    let demoMode: Bool
    let levelMeter = LevelMeterPresentationModel()
    let transcriptPresentation = TranscriptPresentationModel()

    private let defaults: UserDefaults
    private let deviceSelectionStore: any DeviceSelectionPersisting
    private let engine: LiveTranscriptionEngine
    private let overlayServer: OverlayServer
    private let coHostAgent: CoHostAgent
    private let twitchClient: TwitchChatClient
    private let twitchTokenStore: TwitchTokenStore
    private let twitchQuestionPublisher: TwitchQuestionPublisher
    private let committedTextLock = OSAllocatedUnfairLock(initialState: "")
    private let parakeetRecognizer = ParakeetRecognizer()
    private let demoRecognizer = DemoRecognizer()
    private var eventTask: Task<Void, Never>?
    private var sourceObservation: AudioSourceObservation?
    private var servicesStarted = false
    private var isShuttingDown = false
    private var isApplyingDeviceDecision = false
    private var latestEvent: TranscriptEvent
    private var twitchTokens: TwitchTokens?
    private var twitchSender: TwitchUser?
    private var twitchBroadcaster: TwitchUser?
    private var twitchAuthorizationTask: Task<Void, Never>?

    init(
        demoMode: Bool,
        defaults: UserDefaults = .standard,
        deviceSelectionStore: (any DeviceSelectionPersisting)? = nil,
        engine: LiveTranscriptionEngine = LiveTranscriptionEngine(),
        overlayServer: OverlayServer = OverlayServer()
    ) {
        let savedLatency = defaults.string(forKey: PreferenceKey.latencyPreset)
            .flatMap(LatencyPreset.init(rawValue:)) ?? .balanced
        let decodedStyle = defaults.data(forKey: PreferenceKey.overlayStyle)
            .flatMap { try? JSONDecoder().decode(OverlayStyle.self, from: $0) }
        let savedStyle = decodedStyle?.clamped ?? OverlayStyle()
        let initialEvent = TranscriptEvent(overlayStyle: savedStyle)

        self.demoMode = demoMode
        self.defaults = defaults
        self.deviceSelectionStore = deviceSelectionStore
            ?? UserDefaultsDeviceSelectionStore(defaults: defaults)
        self.engine = engine
        self.overlayServer = overlayServer
        self.twitchClient = TwitchChatClient()
        self.twitchTokenStore = TwitchTokenStore()
        let savedCoHostConfig = defaults.data(forKey: PreferenceKey.coHostConfig)
            .flatMap { try? JSONDecoder().decode(CoHostConfig.self, from: $0) }
            ?? CoHostConfig()
        let savedCoHostStyle = defaults.data(forKey: PreferenceKey.coHostStyle)
            .flatMap { try? JSONDecoder().decode(CoHostStyle.self, from: $0) }
            ?? CoHostStyle()
        let savedTwitchChatConfig = defaults.data(forKey: PreferenceKey.twitchChatConfig)
            .flatMap { try? JSONDecoder().decode(TwitchChatConfig.self, from: $0) }
            ?? TwitchChatConfig()
        self.twitchQuestionPublisher = TwitchQuestionPublisher(
            cooldownSeconds: savedCoHostConfig.intervalSeconds
        )
        let savedAvatarStyle = defaults.data(forKey: PreferenceKey.avatarStyle)
            .flatMap { try? JSONDecoder().decode(AvatarStyle.self, from: $0) }?
            .clamped ?? AvatarStyle()
        // No stored value at all means this install has never chosen: adopt the
        // sheet shipped with the app. A stored empty string means the user
        // cleared it deliberately, and a sheet they moved or deleted between
        // launches falls back to the jointed stand-in rather than a dead image.
        let storedSheetPath = defaults.object(forKey: PreferenceKey.avatarSheetPath) as? String
        let savedSheetPath = (storedSheetPath ?? Self.bundledSheetPath)
            .flatMap { $0.isEmpty ? nil : $0 }
            .flatMap { FileManager.default.isReadableFile(atPath: $0) ? $0 : nil }
        self.coHostAgent = CoHostAgent(config: savedCoHostConfig)
        coHostConfig = savedCoHostConfig
        coHostStyle = savedCoHostStyle
        twitchChatConfig = savedTwitchChatConfig
        var resolvedStyle = savedAvatarStyle
        if let savedSheetPath {
            // A sheet adopted from the app bundle has no stored description yet.
            resolvedStyle.sheet = savedAvatarStyle.sheet
                ?? AvatarSheetLoader.describe(path: savedSheetPath)
        } else {
            resolvedStyle.sheet = nil
        }
        avatarStyle = resolvedStyle
        avatarSheetPath = savedSheetPath

        latencyPreset = savedLatency
        overlayStyle = savedStyle
        event = initialEvent
        latestEvent = initialEvent

        if demoMode {
            let demoSource = DemoAudioInput().source
            sources = [demoSource]
            selectedSourceID = demoSource.id
        }
    }

    var overlayURL: URL { overlayServer.overlayURL }
    var isActive: Bool {
        [.loadingModel, .ready, .capturing, .stopping].contains(event.state)
    }
    var canStart: Bool { demoMode || sources.contains { $0.id == selectedSourceID } }
    var canToggleTranscription: Bool {
        event.state != .stopping && (isActive || canStart)
    }
    var selectedSource: AudioSourceDescriptor? {
        sources.first { $0.id == selectedSourceID }
    }
    var hasMissingPersistedDevice: Bool { missingPersistedDeviceUID != nil }
    var selectedSourceDetail: String {
        if hasMissingPersistedDevice {
            return "The saved input is disconnected. Reconnect it or select another device."
        }
        if let detail = selectedSource?.detail, !detail.isEmpty { return detail }
        if sources.isEmpty { return "No Core Audio input device is currently available." }
        return "Choose a microphone or virtual input such as BlackHole 2ch."
    }
    var twitchIsConnected: Bool { twitchConnectionState.isConnected }
    var twitchAuthorizationCode: String? {
        guard case let .authorizing(userCode, _) = twitchConnectionState else { return nil }
        return userCode
    }
    var twitchAuthorizationURL: URL? {
        guard case let .authorizing(_, verificationURI) = twitchConnectionState else { return nil }
        return verificationURI
    }
    var twitchPublisherDetail: String {
        if twitchPublisherStatus.isSending { return "Posting latest question…" }
        let interval = Int(coHostConfig.intervalSeconds.rounded())
        if twitchPublisherStatus.hasPendingQuestion {
            return "Question queued for the next \(interval)-second slot."
        }
        if let error = twitchPublisherStatus.lastError, !error.isEmpty { return error }
        if let nextAllowedAt = twitchPublisherStatus.nextAllowedAt,
           nextAllowedAt > Date() {
            return "Chat cooldown active · max 1 question every \(interval)s."
        }
        return twitchChatConfig.postQuestions
            ? "Questions will post automatically when the co-host produces one."
            : "Posting is off."
    }

    func startServices() async {
        guard !servicesStarted, !isShuttingDown else { return }
        servicesStarted = true
        await engine.setOverlayStyle(overlayStyle)

        overlayServer.setEditorUpdateHandler { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let style = update.overlayStyle {
                    overlayStyle = style
                }
                if let style = update.coHostStyle {
                    coHostStyle = style
                    if let snapshot = latestCoHostSnapshot {
                        overlayServer.publishCoHost(snapshot, style: style)
                    }
                }
                if let style = update.avatarStyle {
                    avatarStyle = style
                }
            }
        }

        overlayServer.setAvatarSheetPath(avatarSheetPath)
        overlayServer.publishAvatar(avatarStyle)

        // Register the transcript provider so the co-host agent can pull current text each tick.
        let lock = committedTextLock
        await coHostAgent.setTranscriptProvider { lock.withLock { $0 } }
        await twitchQuestionPublisher.setStatusHandler { [weak self] status in
            Task { @MainActor [weak self] in
                self?.twitchPublisherStatus = status
            }
        }
        await twitchQuestionPublisher.setCooldown(seconds: coHostConfig.intervalSeconds)
        await twitchQuestionPublisher.setSender { [weak self] message in
            guard let self else { throw TwitchAPIError.notConnected }
            try await self.sendTwitchQuestion(message)
        }
        Task { @MainActor [weak self] in
            await self?.restoreTwitchSessionIfPossible()
        }
        await coHostAgent.start { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self else { return }
                latestCoHostSnapshot = snapshot
                overlayServer.publishCoHost(snapshot, style: coHostStyle)
                if twitchChatConfig.postQuestions, twitchConnectionState.isConnected {
                    Task {
                        await twitchQuestionPublisher.enqueue(
                            question: snapshot.question,
                            questionID: snapshot.id
                        )
                    }
                }
            }
        }

        if !demoMode {
            refreshSources()
            sourceObservation = AudioSourceDiscovery.observeChanges { [weak self] in
                Task { @MainActor in self?.refreshSources() }
            }
        }

        let stream = await engine.events()
        eventTask = Task { [weak self] in
            for await incoming in stream {
                guard let self, !Task.isCancelled else { return }
                let previous = latestEvent
                let transcriptChanged = incoming.committed != previous.committed
                    || incoming.partial != previous.partial
                let presentationChanged = incoming.state != previous.state
                    || incoming.droppedAudio != previous.droppedAudio
                    || incoming.message != previous.message
                    || incoming.modelProgress != previous.modelProgress
                    || incoming.overlayStyle != previous.overlayStyle
                let overlayChanged = incoming.state != previous.state
                    || incoming.overlayCommitted != previous.overlayCommitted
                    || incoming.overlayPartial != previous.overlayPartial
                    || incoming.overlayStyle != previous.overlayStyle

                latestEvent = incoming
                levelMeter.update(incoming.level)
                if transcriptChanged {
                    lock.withLock {
                        $0 = [incoming.committed, incoming.partial]
                            .filter { !$0.isEmpty }
                            .joined(separator: " ")
                    }
                    // Let the co-host react to the first available speech instead of
                    // waiting for its periodic timer, but do not start an analysis
                    // for every replaceable partial hypothesis.
                    let startedSpeaking = previous.committed.isEmpty
                        && previous.partial.isEmpty
                        && (!incoming.committed.isEmpty || !incoming.partial.isEmpty)
                    let committedTextChanged = incoming.committed != previous.committed
                    if startedSpeaking || committedTextChanged {
                        Task { await coHostAgent.analyzeNow() }
                    }
                    transcriptPresentation.update(
                        committed: incoming.committed,
                        partial: incoming.partial
                    )
                    let containsText = !incoming.committed.isEmpty || !incoming.partial.isEmpty
                    if containsText != hasTranscript { hasTranscript = containsText }
                }
                if presentationChanged {
                    event = incoming
                    DispatchQueue.main.async { WindowPerformanceTuner.enforce() }
                }
                if overlayChanged { await overlayServer.broadcast(incoming) }

                if incoming.state == .error {
                    if !demoMode { refreshSources() }
                    if let message = incoming.message, !message.isEmpty {
                        presentError(message: message)
                    }
                }
            }
        }

        do {
            try await overlayServer.start(initial: latestEvent, coHostStyle: coHostStyle)
            overlayOnline = true
        } catch {
            presentError(
                message: "The OBS overlay could not start on 127.0.0.1:\(OverlayServer.defaultPort). Close the app using that port, then relaunch. \(error.localizedDescription)"
            )
        }

        if demoMode { await toggleTranscription() }
    }

    func shutdown() async {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        sourceObservation?.stop()
        sourceObservation = nil
        twitchAuthorizationTask?.cancel()
        twitchAuthorizationTask = nil
        await twitchQuestionPublisher.reset()
        await coHostAgent.stop()
        await engine.shutdown()
        eventTask?.cancel()
        eventTask = nil
        await overlayServer.stop()
        overlayOnline = false
    }

    func connectTwitch() async {
        twitchAuthorizationTask?.cancel()
        twitchAuthorizationTask = nil

        let clientID = twitchChatConfig.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            twitchConnectionState = .error(TwitchAPIError.invalidClientID.localizedDescription)
            return
        }

        twitchConnectionState = .connecting
        if let storedTokens = twitchTokenStore.load(clientID: clientID) {
            do {
                try await establishTwitchSession(storedTokens, clientID: clientID)
                return
            } catch {
                twitchTokenStore.delete(clientID: clientID)
                twitchTokens = nil
                twitchSender = nil
                twitchBroadcaster = nil
            }
        }

        do {
            let authorization = try await twitchClient.beginDeviceAuthorization(clientID: clientID)
            twitchConnectionState = .authorizing(
                userCode: authorization.userCode,
                verificationURI: authorization.verificationURI
            )
            openBrowserURL(authorization.verificationURI)
            twitchAuthorizationTask = Task { @MainActor [weak self] in
                await self?.pollTwitchAuthorization(authorization, clientID: clientID)
            }
        } catch {
            twitchConnectionState = .error(error.localizedDescription)
        }
    }

    func disconnectTwitch() {
        twitchAuthorizationTask?.cancel()
        twitchAuthorizationTask = nil
        let clientID = twitchChatConfig.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        twitchTokenStore.delete(clientID: clientID)
        twitchTokens = nil
        twitchSender = nil
        twitchBroadcaster = nil
        twitchConnectionState = .disconnected
        Task { await twitchQuestionPublisher.reset() }
    }

    func openTwitchAuthorizationPage() {
        guard let twitchAuthorizationURL else { return }
        openBrowserURL(twitchAuthorizationURL)
    }

    private func restoreTwitchSessionIfPossible() async {
        let clientID = twitchChatConfig.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty,
              let storedTokens = twitchTokenStore.load(clientID: clientID),
              !isShuttingDown else { return }
        twitchConnectionState = .connecting
        do {
            try await establishTwitchSession(storedTokens, clientID: clientID)
        } catch let error as TwitchAPIError where error.isUnauthorized {
            // Only revoked/expired credentials justify removing the Keychain
            // item. Network and service failures should not force the user
            // through OAuth again on the next launch.
            twitchTokenStore.delete(clientID: clientID)
            twitchTokens = nil
            twitchSender = nil
            twitchBroadcaster = nil
            twitchConnectionState = .error("Reconnect Twitch to resume chat posting.")
        } catch {
            twitchTokens = nil
            twitchSender = nil
            twitchBroadcaster = nil
            twitchConnectionState = .error(
                "Could not reach Twitch. Your saved connection was kept; retry after the service is available."
            )
        }
    }

    private func pollTwitchAuthorization(
        _ authorization: TwitchDeviceAuthorization,
        clientID: String
    ) async {
        let deadline = Date().addingTimeInterval(authorization.expiresIn)
        var interval = authorization.pollingInterval

        while !Task.isCancelled, Date() < deadline {
            do {
                let tokens = try await twitchClient.pollDeviceAuthorization(
                    clientID: clientID,
                    deviceCode: authorization.deviceCode
                )
                try await establishTwitchSession(tokens, clientID: clientID)
                twitchAuthorizationTask = nil
                return
            } catch let error as TwitchAPIError {
                switch error {
                case .authorizationPending:
                    break
                case .slowDown:
                    interval += 5
                default:
                    twitchConnectionState = .error(error.localizedDescription)
                    twitchAuthorizationTask = nil
                    return
                }
            } catch {
                twitchConnectionState = .error(error.localizedDescription)
                twitchAuthorizationTask = nil
                return
            }

            do {
                try await Task.sleep(for: .seconds(interval))
            } catch {
                return
            }
        }

        guard !Task.isCancelled else { return }
        twitchConnectionState = .error(TwitchAPIError.deviceCodeExpired.localizedDescription)
        twitchAuthorizationTask = nil
    }

    private func establishTwitchSession(
        _ initialTokens: TwitchTokens,
        clientID: String
    ) async throws {
        var tokens = initialTokens
        let sender: TwitchUser
        do {
            sender = try await twitchClient.validate(
                accessToken: tokens.accessToken,
                clientID: clientID
            )
        } catch let error as TwitchAPIError where error.isUnauthorized {
            tokens = try await twitchClient.refreshAccessToken(
                clientID: clientID,
                refreshToken: tokens.refreshToken
            )
            sender = try await twitchClient.validate(
                accessToken: tokens.accessToken,
                clientID: clientID
            )
        }

        let channelLogin = twitchChatConfig.channelLogin
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let broadcaster: TwitchUser
        if channelLogin.isEmpty {
            broadcaster = sender
        } else {
            broadcaster = try await twitchClient.resolveChannel(
                login: channelLogin,
                accessToken: tokens.accessToken,
                clientID: clientID
            )
        }

        try twitchTokenStore.save(tokens, clientID: clientID)
        twitchTokens = tokens
        twitchSender = sender
        twitchBroadcaster = broadcaster
        twitchConnectionState = .connected(
            sender: sender.displayName,
            channel: broadcaster.displayName
        )
        await twitchQuestionPublisher.setEnabled(twitchChatConfig.postQuestions)
    }

    private func sendTwitchQuestion(_ message: String) async throws {
        guard let tokens = twitchTokens,
              let sender = twitchSender,
              let broadcaster = twitchBroadcaster else {
            throw TwitchAPIError.notConnected
        }
        let clientID = twitchChatConfig.clientID.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try await twitchClient.sendChatMessage(
                broadcasterID: broadcaster.id,
                senderID: sender.id,
                message: message,
                accessToken: tokens.accessToken,
                clientID: clientID
            )
        } catch let error as TwitchAPIError where error.isUnauthorized {
            let refreshed = try await twitchClient.refreshAccessToken(
                clientID: clientID,
                refreshToken: tokens.refreshToken
            )
            try twitchTokenStore.save(refreshed, clientID: clientID)
            twitchTokens = refreshed
            try await twitchClient.sendChatMessage(
                broadcasterID: broadcaster.id,
                senderID: sender.id,
                message: message,
                accessToken: refreshed.accessToken,
                clientID: clientID
            )
        }
    }

    func refreshSources() {
        guard !demoMode, !isActive else { return }
        let refreshed = AudioSourceDiscovery.inputDevices()
        let persisted = deviceSelectionStore.load()
        let decision = DeviceSelectionPolicy.decide(
            persistedUID: persisted.uid,
            hasPersistedSelection: persisted.exists,
            availableUIDs: refreshed.map(\.id),
            defaultUID: AudioSourceDiscovery.defaultInputDeviceUID()
        )

        sources = refreshed
        isApplyingDeviceDecision = true
        defer { isApplyingDeviceDecision = false }
        switch decision {
        case .select(let uid):
            selectedSourceID = uid
            missingPersistedDeviceUID = nil
            if !persisted.exists { deviceSelectionStore.save(uid: uid) }
        case .missingPersistedDevice(let uid):
            selectedSourceID = uid
            missingPersistedDeviceUID = uid
        case .noDevices:
            selectedSourceID = ""
            missingPersistedDeviceUID = nil
        }
    }

    func toggleTranscription() async {
        guard event.state != .stopping else { return }
        if isActive {
            await engine.stop()
            return
        }
        do {
            if demoMode {
                try await engine.start(
                    input: DemoAudioInput(),
                    recognizer: demoRecognizer,
                    preset: latencyPreset
                )
            } else {
                guard let source = selectedSource else {
                    throw LiveTranscriptionError.sourceUnavailable("the saved input device")
                }
                try await engine.start(
                    input: MicrophoneAudioInput(source: source),
                    recognizer: parakeetRecognizer,
                    preset: latencyPreset
                )
            }
        } catch is CancellationError {
            return
        } catch {
            presentError(error)
        }
    }

    /// The sprite sheet shipped inside the app bundle. Absent when the raw SPM
    /// binary is run directly, since only the packaged app carries resources.
    static var bundledSheetPath: String? {
        Bundle.main.url(
            forResource: "cohost",
            withExtension: "png",
            subdirectory: "Avatar"
        )?.path
    }

    var avatarSheetName: String? {
        avatarSheetPath.map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    var hasBundledAvatarSheet: Bool { Self.bundledSheetPath != nil }

    var isUsingBundledAvatarSheet: Bool {
        avatarSheetPath != nil && avatarSheetPath == Self.bundledSheetPath
    }

    func useBundledAvatarSheet() {
        guard let path = Self.bundledSheetPath else { return }
        selectAvatarSheet(path: path)
    }

    /// Adopts a sprite sheet the user picked. The image is validated up front so
    /// a bad file surfaces in the app instead of silently blanking the overlay.
    func selectAvatarSheet(
        path: String,
        columns: Int? = nil,
        rows: Int? = nil,
        facing: AvatarSheetFacing? = nil
    ) {
        do {
            _ = try AvatarSheetLoader.load(path: path)
        } catch {
            presentError(error)
            return
        }
        let revision = (avatarStyle.sheet?.revision ?? 0) + 1
        var style = avatarStyle
        style.sheet = AvatarSheetLoader.describe(
            path: path,
            columns: columns,
            rows: rows,
            facing: facing,
            revision: revision
        )
        avatarSheetPath = path
        avatarStyle = style
    }

    /// Re-reads the current sheet with a new grid or facing, keeping every
    /// other setting.
    func updateAvatarSheet(columns: Int, rows: Int, facing: AvatarSheetFacing) {
        guard let path = avatarSheetPath else { return }
        selectAvatarSheet(path: path, columns: columns, rows: rows, facing: facing)
    }

    func clearAvatarSheet() {
        var style = avatarStyle
        style.sheet = nil
        avatarSheetPath = nil
        avatarStyle = style
    }

    func clearTranscript() { Task { await engine.clearTranscript() } }

    func copyTranscript() {
        let text = [latestEvent.committed, latestEvent.partial]
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyOverlayURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(overlayURL.absoluteString, forType: .string)
    }

    func openOverlay(editor: Bool = false) {
        guard editor else {
            openBrowserURL(overlayURL)
            return
        }
        var components = URLComponents(url: overlayURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "edit", value: "1")]
        openBrowserURL(components?.url ?? overlayURL)
    }

    /// Opens web flows in Chrome when it is installed and visibly activates
    /// the browser. Falling back to the user's default browser keeps the app
    /// usable on Macs without Chrome.
    private func openBrowserURL(_ url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true

        if let chromeURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.google.Chrome"
        ) {
            NSWorkspace.shared.open(
                [url],
                withApplicationAt: chromeURL,
                configuration: configuration
            )
            return
        }

        NSWorkspace.shared.open(url, configuration: configuration)
    }
    func dismissError() {
        showingError = false
        permissionRecoveryAvailable = false
    }

    func openPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    private func presentError(_ error: Error) {
        permissionRecoveryAvailable = (error as? LiveTranscriptionError)
            == .microphonePermissionDenied
        errorMessage = error.localizedDescription
        showingError = true
    }

    private func presentError(message: String) {
        permissionRecoveryAvailable = message.hasPrefix("Microphone access is off.")
        errorMessage = message
        showingError = true
    }
}

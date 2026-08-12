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
    }

    @Published private(set) var sources: [AudioSourceDescriptor] = []
    @Published var coHostConfig: CoHostConfig {
        didSet {
            if let data = try? JSONEncoder().encode(coHostConfig) {
                defaults.set(data, forKey: PreferenceKey.coHostConfig)
            }
            Task { await coHostAgent.updateConfig(coHostConfig) }
        }
    }
    @Published var coHostStyle: CoHostStyle {
        didSet {
            if let data = try? JSONEncoder().encode(coHostStyle) {
                defaults.set(data, forKey: PreferenceKey.coHostStyle)
            }
        }
    }
    @Published private(set) var latestCoHostSnapshot: CoHostSnapshot?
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
    private let committedTextLock = OSAllocatedUnfairLock(initialState: "")
    private let parakeetRecognizer = ParakeetRecognizer()
    private let demoRecognizer = DemoRecognizer()
    private var eventTask: Task<Void, Never>?
    private var sourceObservation: AudioSourceObservation?
    private var servicesStarted = false
    private var isShuttingDown = false
    private var isApplyingDeviceDecision = false
    private var latestEvent: TranscriptEvent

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

        let savedCoHostConfig = defaults.data(forKey: PreferenceKey.coHostConfig)
            .flatMap { try? JSONDecoder().decode(CoHostConfig.self, from: $0) }
            ?? CoHostConfig()
        let savedCoHostStyle = defaults.data(forKey: PreferenceKey.coHostStyle)
            .flatMap { try? JSONDecoder().decode(CoHostStyle.self, from: $0) }
            ?? CoHostStyle()
        self.coHostAgent = CoHostAgent(config: savedCoHostConfig)
        coHostConfig = savedCoHostConfig
        coHostStyle = savedCoHostStyle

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
            }
        }

        // Register the transcript provider so the co-host agent can pull current text each tick.
        let lock = committedTextLock
        await coHostAgent.setTranscriptProvider { lock.withLock { $0 } }
        await coHostAgent.start { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self else { return }
                latestCoHostSnapshot = snapshot
                overlayServer.publishCoHost(snapshot, style: coHostStyle)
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
                    // waiting for its periodic timer when a live utterance is active.
                    if !incoming.committed.isEmpty || !incoming.partial.isEmpty {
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
            try await overlayServer.start(initial: latestEvent)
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
        await coHostAgent.stop()
        await engine.shutdown()
        eventTask?.cancel()
        eventTask = nil
        await overlayServer.stop()
        overlayOnline = false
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
            NSWorkspace.shared.open(overlayURL)
            return
        }
        var components = URLComponents(url: overlayURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "edit", value: "1")]
        NSWorkspace.shared.open(components?.url ?? overlayURL)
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

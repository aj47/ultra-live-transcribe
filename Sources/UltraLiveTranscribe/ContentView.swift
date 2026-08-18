import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UltraLiveTranscribeCore

struct ContentView: View {
    @ObservedObject var model: AppViewModel
    @State private var showingOverlaySettings = false
    @State private var showingCoHostSettings = false

    private let signalGreen = Color(red: 0.22, green: 0.78, blue: 0.48)
    private let signalRed = Color(red: 0.92, green: 0.26, blue: 0.24)
    private let warningAmber = Color(red: 0.96, green: 0.65, blue: 0.22)

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            controls
            modelPreparation
            signalMeter
            transcript
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(.dark)
        .alert("Ultra Live Transcribe", isPresented: $model.showingError) {
            if model.permissionRecoveryAvailable {
                Button("Open Microphone Settings") {
                    model.openPrivacySettings()
                    model.dismissError()
                }
            }
            Button("OK", role: .cancel) { model.dismissError() }
        } message: {
            Text(model.errorMessage)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("ULTRA LIVE TRANSCRIBE")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .tracking(1.15)
                    if model.demoMode {
                        Text("DEMO")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(warningAmber.opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(warningAmber)
                    }
                }
                Text("On-device Parakeet · CPU + Neural Engine · no cloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)
            statusBadge
            Label(
                model.overlayOnline ? "OBS ONLINE" : "OBS OFFLINE",
                systemImage: "dot.radiowaves.left.and.right"
            )
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(model.overlayOnline ? signalGreen : .secondary)
            .help(model.overlayURL.absoluteString)
            .accessibilityLabel(model.overlayOnline ? "OBS overlay online" : "OBS overlay offline")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    private var statusBadge: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusLabel)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Transcription status")
        .accessibilityValue(statusLabel)
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                inputDeviceControl
                    .frame(maxWidth: .infinity, alignment: .leading)
                latencyControl
                    .frame(width: 224, alignment: .leading)
                startStopButton
                    .padding(.top, 17)
            }

            VStack(alignment: .leading, spacing: 12) {
                inputDeviceControl
                HStack(alignment: .bottom, spacing: 16) {
                    latencyControl
                    Spacer()
                    startStopButton
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 15)
        .padding(.bottom, 12)
    }

    private var inputDeviceControl: some View {
        controlField("INPUT DEVICE") {
            HStack(spacing: 7) {
                Picker("Input device", selection: $model.selectedSourceID) {
                    if model.hasMissingPersistedDevice {
                        Text("Saved device — disconnected").tag(model.selectedSourceID)
                        Divider()
                    } else if model.sources.isEmpty {
                        Text("No input devices found").tag("")
                    }

                    ForEach(model.sources) { source in
                        Text(sourceMenuLabel(source)).tag(source.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity)
                .disabled(model.isActive || model.demoMode || model.sources.isEmpty)
                .accessibilityHint("Selects the microphone or virtual Core Audio input to transcribe")

                Button {
                    model.refreshSources()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(model.isActive || model.demoMode)
                .help("Refresh input devices")
                .accessibilityLabel("Refresh input devices")
            }

            Text(model.selectedSourceDetail)
                .font(.caption2)
                .foregroundStyle(model.hasMissingPersistedDevice ? warningAmber : .secondary)
                .lineLimit(1)
                .help(model.selectedSourceDetail)
        }
    }

    private var latencyControl: some View {
        controlField("LATENCY PROFILE") {
            Picker("Latency profile", selection: $model.latencyPreset) {
                ForEach(LatencyPreset.allCases) { preset in
                    Text("\(preset.label) — \(preset.rawValue)").tag(preset)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .disabled(model.isActive)

            Text(model.latencyPreset.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(model.latencyPreset.detail)
        }
    }

    private var startStopButton: some View {
        Button {
            Task { await model.toggleTranscription() }
        } label: {
            Label(actionLabel, systemImage: actionIcon)
                .frame(minWidth: 88)
        }
        .buttonStyle(.borderedProminent)
        .tint(model.isActive ? signalRed : signalGreen)
        .controlSize(.large)
        .disabled(!model.canToggleTranscription)
        .keyboardShortcut(.return, modifiers: [.command])
        .help(model.isActive ? "Stop transcription (Command-Return)" : "Start transcription (Command-Return)")
        .accessibilityHint(
            model.event.state == .loadingModel
                ? "Cancels model preparation"
                : "Command-Return"
        )
    }

    @ViewBuilder
    private var modelPreparation: some View {
        if model.event.state == .loadingModel {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(model.event.modelProgress?.detail ?? model.event.message ?? "Preparing local Parakeet model…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if let fraction = model.event.modelProgress?.fractionCompleted {
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if let fraction = model.event.modelProgress?.fractionCompleted {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Model preparation")
        }
    }

    private var signalMeter: some View {
        SignalMeterView(
            model: model.levelMeter,
            isCapturing: model.event.state == .capturing,
            activeColor: signalGreen
        )
    }

    private var transcript: some View {
        TranscriptPanel(
            model: model.transcriptPresentation,
            demoMode: model.demoMode,
            partialColor: NSColor(
                red: 0.22,
                green: 0.78,
                blue: 0.48,
                alpha: 0.72
            )
        )
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                footerStatus
                Spacer(minLength: 8)
                footerActions
            }
            VStack(alignment: .leading, spacing: 8) {
                footerStatus
                HStack {
                    Spacer()
                    footerActions
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var footerStatus: some View {
        HStack(spacing: 10) {
            Text(model.event.message ?? model.latencyPreset.detail)
                .font(.caption)
                .foregroundStyle(model.event.state == .error ? signalRed : .secondary)
                .lineLimit(1)

            if model.event.droppedAudio > 0 {
                Label("\(model.event.droppedAudio) dropped", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(warningAmber)
                    .help("Inference fell behind, so stale queued audio was discarded and the live phrase reset.")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var footerActions: some View {
        HStack(spacing: 8) {
            Button("Clear") { model.clearTranscript() }
                .disabled(!model.hasTranscript)
            Button("Copy") { model.copyTranscript() }
                .disabled(!model.hasTranscript)
                .help("Copy transcript")
            Button {
                model.copyOverlayURL()
            } label: {
                Label("OBS URL", systemImage: "link")
            }
            .help("Copy \(model.overlayURL.absoluteString)")
            Button {
                showingOverlaySettings.toggle()
            } label: {
                Label("Style", systemImage: "textformat.size")
            }
            .popover(isPresented: $showingOverlaySettings, arrowEdge: .bottom) {
                overlaySettings
            }
            Button {
                showingCoHostSettings.toggle()
            } label: {
                Label(model.coHostConfig.enabled ? "Co-host ON" : "Co-host", systemImage: "person.wave.2")
            }
            .popover(isPresented: $showingCoHostSettings, arrowEdge: .bottom) {
                coHostSettings
            }
            Button {
                model.openOverlay(editor: true)
            } label: {
                Label("Edit Preview", systemImage: "slider.horizontal.3")
            }
            .disabled(!model.overlayOnline)
            .help("Open the OBS overlay preview and edit its layout")
        }
    }

    private var overlaySettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("OBS OVERLAY")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .tracking(0.9)
                Text(model.overlayURL.absoluteString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Divider()

            // Position canvas — drag to reposition the caption box
            VStack(alignment: .leading, spacing: 6) {
                Text("Position")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                OverlayPositionCanvas(
                    positionX: overlayPositionXBinding,
                    positionY: overlayPositionYBinding,
                    captionWidth: model.overlayStyle.captionWidth,
                    lineCount: model.overlayStyle.lineCount
                )
                .frame(height: 130)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }

            VStack(alignment: .leading, spacing: 7) {
                settingLabel(
                    "Width",
                    value: Int((model.overlayStyle.captionWidth * 100).rounded()).formatted() + "%"
                )
                Slider(
                    value: overlayCaptionWidthBinding,
                    in: OverlayStyle.captionWidthRange,
                    step: 0.01
                )
                .accessibilityLabel("Caption width")
                .accessibilityValue(
                    Int((model.overlayStyle.captionWidth * 100).rounded()).formatted() + " percent"
                )
            }

            Divider()

            Stepper(value: overlayLineCountBinding, in: OverlayStyle.lineRange) {
                settingLabel("Lines", value: "\(model.overlayStyle.lineCount)")
            }

            VStack(alignment: .leading, spacing: 7) {
                settingLabel("Font size", value: "\(model.overlayStyle.fontSize) px")
                Slider(
                    value: overlayFontSizeBinding,
                    in: Double(OverlayStyle.fontSizeRange.lowerBound)...Double(OverlayStyle.fontSizeRange.upperBound),
                    step: 1
                )
                .accessibilityLabel("Overlay font size")
                .accessibilityValue("\(model.overlayStyle.fontSize) pixels")
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Alignment")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Overlay alignment", selection: overlayAlignmentBinding) {
                    ForEach(OverlayTextAlignment.allCases) { alignment in
                        Text(alignment.label).tag(alignment)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 7) {
                settingLabel(
                    "Background",
                    value: model.overlayStyle.backgroundOpacity.formatted(
                        .percent.precision(.fractionLength(0))
                    )
                )
                Slider(
                    value: overlayBackgroundBinding,
                    in: OverlayStyle.backgroundOpacityRange,
                    step: 0.05
                )
                .accessibilityLabel("Overlay background opacity")
                .accessibilityValue(
                    model.overlayStyle.backgroundOpacity.formatted(
                        .percent.precision(.fractionLength(0))
                    )
                )
            }

            Text("Changes are saved and sent to connected OBS Browser Sources immediately.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 360)
    }

    private var coHostSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CO-HOST AGENT")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .tracking(0.9)
                    Text("Analyzes the transcript every \(Int(model.coHostConfig.intervalSeconds))s with the local Pi agent.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Enable Co-host", isOn: coHostEnabledBinding)
                    .toggleStyle(.switch)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Screen Vision", isOn: coHostVisionBinding)
                        .toggleStyle(.switch)
                    Text("Attaches a screenshot of the main display to every analysis. macOS asks for Screen Recording permission the first time.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 7) {
                    settingLabel("Interval", value: "\(Int(model.coHostConfig.intervalSeconds))s")
                    Slider(
                        value: coHostIntervalBinding,
                        in: CoHostConfig.intervalRange,
                        step: 5
                    )
                    .accessibilityLabel("Co-host analysis interval")
                    .accessibilityValue("\(Int(model.coHostConfig.intervalSeconds)) seconds")
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Panel Position")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    CoHostPositionCanvas(
                        positionX: coHostPositionXBinding,
                        positionY: coHostPositionYBinding
                    )
                    .frame(height: 130)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                Toggle("Panel Visible", isOn: coHostVisibleBinding)
                    .toggleStyle(.switch)
                    .font(.caption)

                Divider()

                avatarSettings

                Divider()

                twitchChatSettings

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("EXTERNAL CHAT BOT (SSE)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.85)
                        .foregroundStyle(.secondary)
                    Text("For external bots or custom integrations, subscribe to the feed below:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("http://127.0.0.1:7357/cohost-events")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                    Text("Each event is type \"cohost\" carrying JSON with snapshot.question.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
        }
        .frame(width: 380, height: 720)
    }

    private var avatarSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("CO-HOST AVATAR")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(0.85)
                    .foregroundStyle(.secondary)
                Text("Stands in the free space of your scene, walks over to hand the panel each new question, and points things out.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Toggle("Show Avatar", isOn: $model.avatarStyle.enabled)
                .toggleStyle(.switch)
                .font(.caption)

            VStack(alignment: .leading, spacing: 4) {
                Picker("Spot", selection: $model.avatarStyle.placement) {
                    ForEach(AvatarPlacement.allCases) { placement in
                        Text(placement.label).tag(placement)
                    }
                }
                .pickerStyle(.menu)
                .font(.caption)
                Text(model.avatarStyle.placement.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 7) {
                settingLabel(
                    "Size",
                    value: "\(Int((model.avatarStyle.scale * 100).rounded()))%"
                )
                Slider(
                    value: $model.avatarStyle.scale,
                    in: AvatarStyle.scaleRange,
                    step: 0.05
                )
                .accessibilityLabel("Avatar size")
                .accessibilityValue("\(Int((model.avatarStyle.scale * 100).rounded())) percent")
            }

            Toggle("Speech Bubble", isOn: $model.avatarStyle.speechBubbles)
                .toggleStyle(.switch)
                .font(.caption)
            Toggle("Walk Questions To The Panel", isOn: $model.avatarStyle.deliversToPanel)
                .toggleStyle(.switch)
                .font(.caption)
            Toggle("Point Things Out", isOn: $model.avatarStyle.gestures)
                .toggleStyle(.switch)
                .font(.caption)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button("Choose Sprite Sheet…") { chooseAvatarSheet() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    if model.hasBundledAvatarSheet, !model.isUsingBundledAvatarSheet {
                        Button("Use Shipped") { model.useBundledAvatarSheet() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    if model.avatarSheetName != nil {
                        Button("Clear") { model.clearAvatarSheet() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                if model.isUsingBundledAvatarSheet {
                    Text("Using the sheet shipped with the app.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let name = model.avatarSheetName {
                    Text(name)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("No sheet selected — using the built-in jointed co-host.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let sheet = model.avatarStyle.sheet {
                    Stepper(value: avatarSheetColumnsBinding, in: AvatarSheet.columnRange) {
                        settingLabel("Columns", value: "\(sheet.columns)")
                    }
                    Stepper(value: avatarSheetRowsBinding, in: AvatarSheet.rowRange) {
                        settingLabel("Rows", value: "\(sheet.rows)")
                    }
                    Picker("Artwork", selection: avatarSheetFacingBinding) {
                        ForEach(AvatarSheetFacing.allCases) { facing in
                            Text(facing.label).tag(facing)
                        }
                    }
                    .pickerStyle(.segmented)
                    .font(.caption)
                    .help("Which way the character is drawn before the overlay mirrors it")
                    Text("Row 1 is the turnaround, row 2 the gestures, row 3 the walk cycle. Drop a matching \(sheetSidecarName) beside the image to remap poses.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Open Edit Preview to drag the avatar and the amber chat/me zones it keeps clear of.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var sheetSidecarName: String {
        guard let name = model.avatarSheetName else { return "sheet.json" }
        return (name as NSString).deletingPathExtension + ".json"
    }

    private func chooseAvatarSheet() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP]
        panel.message = "Choose a co-host sprite sheet (PNG, WebP, JPEG, or GIF)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.selectAvatarSheet(path: url.path)
    }

    private var avatarSheetColumnsBinding: Binding<Int> {
        Binding(
            get: { model.avatarStyle.sheet?.columns ?? 6 },
            set: { model.updateAvatarSheet(
                columns: $0,
                rows: model.avatarStyle.sheet?.rows ?? 5,
                facing: model.avatarStyle.sheet?.facing ?? .right
            )}
        )
    }

    private var avatarSheetRowsBinding: Binding<Int> {
        Binding(
            get: { model.avatarStyle.sheet?.rows ?? 5 },
            set: { model.updateAvatarSheet(
                columns: model.avatarStyle.sheet?.columns ?? 6,
                rows: $0,
                facing: model.avatarStyle.sheet?.facing ?? .right
            )}
        )
    }

    private var avatarSheetFacingBinding: Binding<AvatarSheetFacing> {
        Binding(
            get: { model.avatarStyle.sheet?.facing ?? .right },
            set: { model.updateAvatarSheet(
                columns: model.avatarStyle.sheet?.columns ?? 6,
                rows: model.avatarStyle.sheet?.rows ?? 5,
                facing: $0
            )}
        )
    }

    private var twitchChatSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TWITCH CHAT")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(0.85)
                    .foregroundStyle(.secondary)
                Text("Post the latest co-host question directly to Twitch chat.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if !model.twitchIsConnected {
                VStack(alignment: .leading, spacing: 5) {
                    Text("ONE-TIME SETUP")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.75)
                    Text("1. Create a Public Twitch app.")
                    Text("2. Enter https://localhost, then click Add.")
                        .font(.system(size: 11, design: .monospaced))
                    Text("3. Choose Chat Bot, click Create, then paste the Client ID below.")
                    Text("No client secret is needed. Connect opens Twitch activation automatically.")
                    Link("Open Twitch Developer Console", destination: URL(string: "https://dev.twitch.tv/console/apps/create")!)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Client ID")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Public Twitch Client ID", text: twitchClientIDBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Channel login")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("your_channel", text: twitchChannelBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                Text("Leave blank to post to the authorized account’s channel.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Toggle("Post questions to Twitch", isOn: twitchPostQuestionsBinding)
                .toggleStyle(.switch)

            HStack(spacing: 8) {
                if model.twitchIsConnected {
                    Button("Disconnect") {
                        model.disconnectTwitch()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        Task { await model.connectTwitch() }
                    } label: {
                        Label(
                            model.twitchConnectionState == .connecting
                                ? "Connecting…"
                                : "Connect Twitch",
                            systemImage: "link"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.twitchConnectionState == .connecting)
                    .accessibilityHint("Enter a Twitch Client ID first, or create one using the link above.")
                }
                Spacer()
                Text("1 question / \(Int(model.coHostConfig.intervalSeconds.rounded()))s max")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            Label(
                model.twitchConnectionState.displayText,
                systemImage: model.twitchIsConnected ? "checkmark.circle.fill" : "info.circle"
            )
            .font(.caption2)
            .foregroundStyle(model.twitchIsConnected ? signalGreen : .secondary)
            .lineLimit(2)

            if let code = model.twitchAuthorizationCode {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Enter this code at twitch.tv/activate:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text(code)
                            .font(.system(size: 18, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button("Open") {
                            model.openTwitchAuthorizationPage()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }

            Text(model.twitchPublisherDetail)
                .font(.caption2)
                .foregroundStyle(model.twitchPublisherStatus.lastError == nil ? .secondary : signalRed)
                .lineLimit(2)
        }
    }

    private func controlField<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(0.85)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func settingLabel(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .monospacedDigit()
        }
        .font(.caption)
    }

    private func sourceMenuLabel(_ source: AudioSourceDescriptor) -> String {
        guard let detail = source.detail, !detail.isEmpty else { return source.name }
        return "\(source.name) — \(detail)"
    }

    private var actionLabel: String {
        switch model.event.state {
        case .loadingModel: "Cancel"
        case .ready, .capturing: "Stop"
        case .stopping: "Stopping"
        case .idle, .error: "Start"
        }
    }

    private var actionIcon: String {
        switch model.event.state {
        case .loadingModel: "xmark"
        case .ready, .capturing, .stopping: "stop.fill"
        case .idle, .error: "waveform"
        }
    }

    private var statusColor: Color {
        switch model.event.state {
        case .capturing: signalRed
        case .ready, .loadingModel, .stopping: warningAmber
        case .error: signalRed
        case .idle: .secondary.opacity(0.55)
        }
    }

    private var statusLabel: String {
        switch model.event.state {
        case .idle: "IDLE"
        case .loadingModel: "LOADING"
        case .ready: "READY"
        case .capturing: "LIVE"
        case .stopping: "STOPPING"
        case .error: "ERROR"
        }
    }

    private var overlayLineCountBinding: Binding<Int> {
        Binding(
            get: { model.overlayStyle.lineCount },
            set: { updateOverlayStyle(lineCount: $0) }
        )
    }

    private var overlayFontSizeBinding: Binding<Double> {
        Binding(
            get: { Double(model.overlayStyle.fontSize) },
            set: { updateOverlayStyle(fontSize: Int($0.rounded())) }
        )
    }

    private var overlayAlignmentBinding: Binding<OverlayTextAlignment> {
        Binding(
            get: { model.overlayStyle.alignment },
            set: { updateOverlayStyle(alignment: $0) }
        )
    }

    private var overlayBackgroundBinding: Binding<Double> {
        Binding(
            get: { model.overlayStyle.backgroundOpacity },
            set: { updateOverlayStyle(backgroundOpacity: $0) }
        )
    }

    private var overlayPositionXBinding: Binding<Double> {
        Binding(
            get: { model.overlayStyle.positionX },
            set: { updateOverlayStyle(positionX: $0) }
        )
    }

    private var overlayPositionYBinding: Binding<Double> {
        Binding(
            get: { model.overlayStyle.positionY },
            set: { updateOverlayStyle(positionY: $0) }
        )
    }

    private var overlayCaptionWidthBinding: Binding<Double> {
        Binding(
            get: { model.overlayStyle.captionWidth },
            set: { updateOverlayStyle(captionWidth: $0) }
        )
    }

    private func updateOverlayStyle(
        lineCount: Int? = nil,
        fontSize: Int? = nil,
        alignment: OverlayTextAlignment? = nil,
        backgroundOpacity: Double? = nil,
        positionX: Double? = nil,
        positionY: Double? = nil,
        captionWidth: Double? = nil
    ) {
        model.overlayStyle = OverlayStyle(
            lineCount: lineCount ?? model.overlayStyle.lineCount,
            fontSize: fontSize ?? model.overlayStyle.fontSize,
            alignment: alignment ?? model.overlayStyle.alignment,
            backgroundOpacity: backgroundOpacity ?? model.overlayStyle.backgroundOpacity,
            positionX: positionX ?? model.overlayStyle.positionX,
            positionY: positionY ?? model.overlayStyle.positionY,
            captionWidth: captionWidth ?? model.overlayStyle.captionWidth
        )
    }

    // MARK: - Co-host bindings

    private var coHostEnabledBinding: Binding<Bool> {
        Binding(
            get: { model.coHostConfig.enabled },
            set: { model.coHostConfig = CoHostConfig(
                baseURL: model.coHostConfig.baseURL,
                apiKey: model.coHostConfig.apiKey,
                model: model.coHostConfig.model,
                intervalSeconds: model.coHostConfig.intervalSeconds,
                enabled: $0,
                visionEnabled: model.coHostConfig.visionEnabled
            )}
        )
    }

    private var coHostIntervalBinding: Binding<Double> {
        Binding(
            get: { model.coHostConfig.intervalSeconds },
            set: { model.coHostConfig = CoHostConfig(
                baseURL: model.coHostConfig.baseURL,
                apiKey: model.coHostConfig.apiKey,
                model: model.coHostConfig.model,
                intervalSeconds: $0,
                enabled: model.coHostConfig.enabled,
                visionEnabled: model.coHostConfig.visionEnabled
            )}
        )
    }

    private var coHostVisionBinding: Binding<Bool> {
        Binding(
            get: { model.coHostConfig.visionEnabled },
            set: { model.coHostConfig = CoHostConfig(
                baseURL: model.coHostConfig.baseURL,
                apiKey: model.coHostConfig.apiKey,
                model: model.coHostConfig.model,
                intervalSeconds: model.coHostConfig.intervalSeconds,
                enabled: model.coHostConfig.enabled,
                visionEnabled: $0
            )}
        )
    }

    private var coHostPositionXBinding: Binding<Double> {
        Binding(
            get: { model.coHostStyle.positionX },
            set: { model.coHostStyle = CoHostStyle(
                positionX: $0,
                positionY: model.coHostStyle.positionY,
                width: model.coHostStyle.width,
                height: model.coHostStyle.height,
                fontSize: model.coHostStyle.fontSize,
                visible: model.coHostStyle.visible
            )}
        )
    }

    private var coHostPositionYBinding: Binding<Double> {
        Binding(
            get: { model.coHostStyle.positionY },
            set: { model.coHostStyle = CoHostStyle(
                positionX: model.coHostStyle.positionX,
                positionY: $0,
                width: model.coHostStyle.width,
                height: model.coHostStyle.height,
                fontSize: model.coHostStyle.fontSize,
                visible: model.coHostStyle.visible
            )}
        )
    }

    private var coHostVisibleBinding: Binding<Bool> {
        Binding(
            get: { model.coHostStyle.visible },
            set: { model.coHostStyle = CoHostStyle(
                positionX: model.coHostStyle.positionX,
                positionY: model.coHostStyle.positionY,
                width: model.coHostStyle.width,
                height: model.coHostStyle.height,
                fontSize: model.coHostStyle.fontSize,
                visible: $0
            )}
        )
    }

    // MARK: - Twitch bindings

    private var twitchClientIDBinding: Binding<String> {
        Binding(
            get: { model.twitchChatConfig.clientID },
            set: { model.twitchChatConfig = TwitchChatConfig(
                clientID: $0,
                channelLogin: model.twitchChatConfig.channelLogin,
                postQuestions: model.twitchChatConfig.postQuestions
            )}
        )
    }

    private var twitchChannelBinding: Binding<String> {
        Binding(
            get: { model.twitchChatConfig.channelLogin },
            set: { model.twitchChatConfig = TwitchChatConfig(
                clientID: model.twitchChatConfig.clientID,
                channelLogin: $0,
                postQuestions: model.twitchChatConfig.postQuestions
            )}
        )
    }

    private var twitchPostQuestionsBinding: Binding<Bool> {
        Binding(
            get: { model.twitchChatConfig.postQuestions },
            set: { model.twitchChatConfig = TwitchChatConfig(
                clientID: model.twitchChatConfig.clientID,
                channelLogin: model.twitchChatConfig.channelLogin,
                postQuestions: $0
            )}
        )
    }
}

/// A 16:9 drag canvas for repositioning the co-host panel (top-left anchor).
private struct CoHostPositionCanvas: View {
    @Binding var positionX: Double
    @Binding var positionY: Double

    private let panelW: CGFloat = 0.22
    private let panelH: CGFloat = 0.14

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let bw = panelW * w
            let bh = panelH * h

            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.82)
                Canvas { ctx, size in
                    var path = Path()
                    path.move(to: CGPoint(x: size.width / 3, y: 0))
                    path.addLine(to: CGPoint(x: size.width / 3, y: size.height))
                    path.move(to: CGPoint(x: 2 * size.width / 3, y: 0))
                    path.addLine(to: CGPoint(x: 2 * size.width / 3, y: size.height))
                    path.move(to: CGPoint(x: 0, y: size.height / 3))
                    path.addLine(to: CGPoint(x: size.width, y: size.height / 3))
                    path.move(to: CGPoint(x: 0, y: 2 * size.height / 3))
                    path.addLine(to: CGPoint(x: size.width, y: 2 * size.height / 3))
                    ctx.stroke(path, with: .color(.white.opacity(0.07)), lineWidth: 0.5)
                }
                let boxX = CGFloat(positionX) * w
                let boxY = CGFloat(positionY) * h
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.green.opacity(0.20))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(Color.green.opacity(0.80), lineWidth: 1.5)
                    )
                    .frame(width: max(8, bw), height: max(4, bh))
                    .offset(
                        x: max(0, min(boxX, w - max(8, bw))),
                        y: max(0, min(boxY, h - max(4, bh)))
                    )
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        positionX = max(0, min(value.location.x / w, 1 - panelW))
                        positionY = max(0, min(value.location.y / h, 1 - panelH))
                    }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
        }
        .aspectRatio(16 / 9, contentMode: .fit)
    }
}

/// A 16:9 drag canvas for repositioning the OBS caption box.
private struct OverlayPositionCanvas: View {
    @Binding var positionX: Double   // 0–1, horizontal center of box
    @Binding var positionY: Double   // 0–1, vertical anchor (bottom of box)
    let captionWidth: Double
    let lineCount: Int

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            // Approximate box dimensions proportional to canvas size
            let bw = CGFloat(captionWidth) * w
            let bh = CGFloat(lineCount) * h * 0.095

            ZStack(alignment: .topLeading) {
                // Simulated OBS scene background
                Color.black.opacity(0.82)

                // Subtle rule-of-thirds grid
                Canvas { ctx, size in
                    var path = Path()
                    path.move(to: CGPoint(x: size.width / 3, y: 0))
                    path.addLine(to: CGPoint(x: size.width / 3, y: size.height))
                    path.move(to: CGPoint(x: 2 * size.width / 3, y: 0))
                    path.addLine(to: CGPoint(x: 2 * size.width / 3, y: size.height))
                    path.move(to: CGPoint(x: 0, y: size.height / 3))
                    path.addLine(to: CGPoint(x: size.width, y: size.height / 3))
                    path.move(to: CGPoint(x: 0, y: 2 * size.height / 3))
                    path.addLine(to: CGPoint(x: size.width, y: 2 * size.height / 3))
                    ctx.stroke(path, with: .color(.white.opacity(0.07)), lineWidth: 0.5)
                }

                // Caption box indicator — bottom-center anchored at (positionX, positionY)
                let boxX = CGFloat(positionX) * w - bw / 2
                let boxY = CGFloat(positionY) * h - bh
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.blue.opacity(0.20))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(Color.blue.opacity(0.80), lineWidth: 1.5)
                    )
                    .frame(width: max(8, bw), height: max(4, bh))
                    .offset(
                        x: max(0, min(boxX, w - max(8, bw))),
                        y: max(0, min(boxY, h - max(4, bh)))
                    )
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let rawX = value.location.x / w
                        let rawY = value.location.y / h
                        positionX = max(0, min(rawX, 1))
                        // Keep bottom of box from leaving the canvas
                        let minY = bh / h
                        positionY = max(minY, min(rawY, 1))
                    }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
        }
        .aspectRatio(16 / 9, contentMode: .fit)
    }
}

private struct SignalMeterView: View {
    @ObservedObject var model: LevelMeterPresentationModel
    let isCapturing: Bool
    let activeColor: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.secondary.opacity(0.12))
                Rectangle()
                    .fill(isCapturing ? activeColor : Color.secondary.opacity(0.32))
                    .frame(width: meterWidth(available: geometry.size.width))
            }
        }
        .frame(height: 5)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(model.level * 100)) percent")
    }

    private func meterWidth(available: CGFloat) -> CGFloat {
        guard model.level > 0 else { return 0 }
        return max(2, available * CGFloat(model.level))
    }
}

private struct TranscriptPanel: View {
    @ObservedObject var model: TranscriptPresentationModel
    let demoMode: Bool
    let partialColor: NSColor

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.isEmpty {
                emptyTranscript
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
            } else {
                TranscriptTextView(
                    committed: model.committed,
                    partial: model.partial,
                    partialColor: partialColor
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.3))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rolling transcript")
        .accessibilityValue(model.accessibilityText.isEmpty ? "No transcript" : model.accessibilityText)
    }

    private var emptyTranscript: some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: "captions.bubble")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text(demoMode ? "Demo signal ready" : "Ready for live words")
                .font(.title3.weight(.semibold))
            Text(
                demoMode
                    ? "Sample captions begin automatically without microphone access or a model download."
                    : "Choose an input and press Start. The first run downloads the selected local model; replaceable partial words appear here and in OBS."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 580, alignment: .leading)
        }
        .padding(.top, 18)
    }
}

private struct TranscriptTextView: NSViewRepresentable {
    let committed: String
    let partial: String
    let partialColor: NSColor

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context _: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = NSTextView(frame: scrollView.contentView.bounds)
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.textContainerInset = NSSize(width: 28, height: 24)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.contentView.bounds.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard context.coordinator.committed != committed
                || context.coordinator.partial != partial
                || context.coordinator.partialColor != partialColor,
              let textView = scrollView.documentView as? NSTextView
        else { return }

        context.coordinator.committed = committed
        context.coordinator.partial = partial
        context.coordinator.partialColor = partialColor

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 8
        let baseFont = NSFont.systemFont(ofSize: 27, weight: .regular)
        let roundedFont = baseFont.fontDescriptor.withDesign(.rounded)
            .flatMap { NSFont(descriptor: $0, size: 27) } ?? baseFont
        let stableAttributes: [NSAttributedString.Key: Any] = [
            .font: roundedFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let partialAttributes: [NSAttributedString.Key: Any] = [
            .font: roundedFont,
            .foregroundColor: partialColor,
            .paragraphStyle: paragraph,
        ]
        let rendered = NSMutableAttributedString(
            string: committed + (committed.isEmpty || partial.isEmpty ? "" : " "),
            attributes: stableAttributes
        )
        rendered.append(NSAttributedString(string: partial, attributes: partialAttributes))
        textView.textStorage?.setAttributedString(rendered)
        textView.scrollToEndOfDocument(nil)
    }

    final class Coordinator {
        var committed = ""
        var partial = ""
        var partialColor: NSColor?
    }
}

import AppKit
import SwiftUI

@MainActor
private protocol HostingViewSizingControlling: AnyObject {
    var sizingOptions: NSHostingSizingOptions { get set }
}

extension NSHostingView: HostingViewSizingControlling {}

@MainActor
enum WindowPerformanceTuner {
    static func enforce() {
        guard let window = NSApplication.shared.windows.first(where: \NSWindow.isVisible)
        else { return }
        let desiredMinimum = NSSize(width: 780, height: 560)
        if window.minSize != desiredMinimum { window.minSize = desiredMinimum }
        if let hostingView = window.contentView as? any HostingViewSizingControlling,
           !hostingView.sizingOptions.isEmpty {
            hostingView.sizingOptions = []
        }
    }
}

@MainActor
final class ApplicationLifecycleDelegate: NSObject, NSApplicationDelegate {
    private weak var model: AppViewModel?
    private var terminationInFlight = false

    func attach(_ model: AppViewModel) {
        self.model = model
        // Set a static AppKit minimum once. Expressing this as a changing
        // SwiftUI content minimum makes AppKit recompute the full view graph on
        // every partial caption update.
        configureWindowSizing()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.configureWindowSizing()
        }
    }

    private func configureWindowSizing() {
        WindowPerformanceTuner.enforce()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        guard !terminationInFlight else { return .terminateLater }
        terminationInFlight = true

        // Let the single lifecycle owner stop capture, drain/cancel inference,
        // release Core ML, and close every SSE client before AppKit exits.
        Task { @MainActor [weak self] in
            await model.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
            self?.terminationInFlight = false
        }
        return .terminateLater
    }
}

@main
struct UltraLiveTranscribeApp: App {
    @NSApplicationDelegateAdaptor(ApplicationLifecycleDelegate.self)
    private var lifecycleDelegate

    @StateObject private var model = AppViewModel(
        demoMode: CommandLine.arguments.contains("--demo")
    )

    var body: some Scene {
        Window("Ultra Live Transcribe", id: "main") {
            ContentView(model: model)
                .task {
                    lifecycleDelegate.attach(model)
                    await model.startServices()
                }
        }
        .defaultSize(width: 940, height: 650)
        .commands {
            CommandGroup(after: .newItem) {
                Button(model.isActive ? "Stop Transcription" : "Start Transcription") {
                    Task { await model.toggleTranscription() }
                }
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(!model.canToggleTranscription)

                Divider()

                Button("Clear Transcript") {
                    model.clearTranscript()
                }
                .disabled(!model.hasTranscript)
            }
        }
    }
}

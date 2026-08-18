import Foundation
import Network

/// Loopback-only HTTP/SSE server for the OBS caption overlay.
public final class OverlayServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 7_357
    public static let defaultHost = "127.0.0.1"

    public let port: UInt16

    public var overlayURL: URL {
        URL(string: "http://\(Self.defaultHost):\(port)/overlay")!
    }

    public var healthURL: URL {
        URL(string: "http://\(Self.defaultHost):\(port)/healthz")!
    }

    private enum Lifecycle { case stopped, starting, running, stopping }

    private final class Client: @unchecked Sendable {
        let id = UUID()
        let connection: NWConnection
        var requestBuffer = Data()
        var didRoute = false
        var isEventStream = false
        var isCoHostEventStream = false
        var sendInFlight = false
        var pendingEvent: Data?

        var isAnyEventStream: Bool { isEventStream || isCoHostEventStream }
        init(connection: NWConnection) { self.connection = connection }
    }

    private let queue = DispatchQueue(
        label: "com.techfren.ultralivetranscribe.overlay-server",
        qos: .utility
    )
    private let maximumRequestBytes = 8 * 1_024
    private let maximumEventStreamClients = 8
    private let minimumBroadcastIntervalNanoseconds: UInt64 = 100_000_000
    private let keepaliveInterval: TimeInterval

    private var lifecycle: Lifecycle = .stopped
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var keepaliveTimer: DispatchSourceTimer?
    private var pendingBroadcast: DispatchWorkItem?
    private var broadcastGeneration: UInt64 = 0
    private var lastBroadcastUptimeNanoseconds: UInt64?
    private var broadcastDeliveryCount = 0
    private var latestEvent: TranscriptEvent
    private var latestCoHostSnapshot: CoHostSnapshot?
    private var latestCoHostStyle: CoHostStyle = CoHostStyle()
    private var latestAvatarStyle = AvatarStyle()
    private var avatarSheetPath: String?
    private var editorUpdateHandler: (@Sendable (OverlayEditorUpdate) -> Void)?
    private var startContinuation: CheckedContinuation<Void, any Error>?

    public init(
        port: UInt16 = OverlayServer.defaultPort,
        initialEvent: TranscriptEvent = TranscriptEvent(),
        keepaliveInterval: TimeInterval = 15
    ) {
        self.port = port
        self.latestEvent = initialEvent
        self.keepaliveInterval = max(1, keepaliveInterval)
    }

    deinit {
        listener?.cancel()
        keepaliveTimer?.cancel()
        pendingBroadcast?.cancel()
        clients.values.forEach { $0.connection.cancel() }
    }

    public func start(
        initial: TranscriptEvent,
        coHostStyle: CoHostStyle = CoHostStyle()
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                latestEvent = initial
                latestCoHostStyle = coHostStyle
                startOnQueue(continuation)
            }
        }
    }

    public func start() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in startOnQueue(continuation) }
        }
    }

    public func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                stopOnQueue()
                continuation.resume()
            }
        }
    }

    public func publish(_ event: TranscriptEvent) {
        queue.async { [self] in broadcastOnQueue(event) }
    }

    public func broadcast(_ event: TranscriptEvent) async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                broadcastOnQueue(event)
                continuation.resume()
            }
        }
    }

    public func publishCoHost(_ snapshot: CoHostSnapshot, style: CoHostStyle) {
        queue.async { [self] in broadcastCoHostOnQueue(snapshot, style: style) }
    }

    public func publishAvatar(_ style: AvatarStyle) {
        queue.async { [self] in broadcastAvatarOnQueue(style.clamped) }
    }

    /// Points `/avatar/sheet` at a sprite sheet the user explicitly selected.
    /// Passing `nil` returns the overlay to its built-in vector stand-in.
    public func setAvatarSheetPath(_ path: String?) {
        queue.async { [self] in avatarSheetPath = path }
    }

    /// Receives style changes made in the browser-based overlay editor.
    public func setEditorUpdateHandler(
        _ handler: @escaping @Sendable (OverlayEditorUpdate) -> Void
    ) {
        queue.async { [self] in editorUpdateHandler = handler }
    }

    public func snapshot() async -> TranscriptEvent {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: latestEvent) }
        }
    }

    public func isRunning() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: lifecycle == .running) }
        }
    }

    func metrics() async -> OverlayServerMetrics {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                continuation.resume(returning: OverlayServerMetrics(
                    eventStreamClients: clients.values.filter(\.isEventStream).count,
                    broadcastDeliveries: broadcastDeliveryCount
                ))
            }
        }
    }

    private func startOnQueue(_ continuation: CheckedContinuation<Void, any Error>) {
        guard lifecycle == .stopped else {
            continuation.resume(throwing: LiveTranscriptionError.server(
                "Port \(port) is already being started or used by this server."
            ))
            return
        }
        guard let networkPort = NWEndpoint.Port(rawValue: port) else {
            continuation.resume(throwing: LiveTranscriptionError.server("Port \(port) is invalid."))
            return
        }

        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(
                host: NWEndpoint.Host(Self.defaultHost),
                port: networkPort
            )
            let newListener = try NWListener(using: parameters)
            lifecycle = .starting
            listener = newListener
            startContinuation = continuation
            broadcastDeliveryCount = 0
            newListener.stateUpdateHandler = { [weak self] in self?.handleListenerState($0) }
            newListener.newConnectionHandler = { [weak self] in self?.accept($0) }
            newListener.start(queue: queue)
        } catch {
            lifecycle = .stopped
            listener = nil
            continuation.resume(throwing: LiveTranscriptionError.server(error.localizedDescription))
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard lifecycle == .starting else { return }
            lifecycle = .running
            startKeepaliveTimer()
            startContinuation?.resume()
            startContinuation = nil
        case .failed(let error), .waiting(let error):
            guard lifecycle == .starting else { return }
            let continuation = startContinuation
            startContinuation = nil
            cleanupOnQueue()
            continuation?.resume(throwing: LiveTranscriptionError.server(
                "Could not bind 127.0.0.1:\(port). Close the app using that port and try again. \(error.localizedDescription)"
            ))
        case .cancelled:
            if lifecycle == .starting {
                startContinuation?.resume(throwing: LiveTranscriptionError.server("Startup was cancelled."))
                startContinuation = nil
            }
            cleanupOnQueue()
        case .setup:
            break
        @unknown default:
            break
        }
    }

    private func stopOnQueue() {
        guard lifecycle != .stopped else { return }
        lifecycle = .stopping
        if let continuation = startContinuation {
            startContinuation = nil
            continuation.resume(throwing: LiveTranscriptionError.server("Startup was cancelled."))
        }
        cleanupOnQueue()
    }

    private func cleanupOnQueue() {
        keepaliveTimer?.cancel()
        keepaliveTimer = nil
        pendingBroadcast?.cancel()
        pendingBroadcast = nil
        broadcastGeneration &+= 1
        lastBroadcastUptimeNanoseconds = nil
        clients.values.forEach { $0.connection.cancel() }
        clients.removeAll(keepingCapacity: false)
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        lifecycle = .stopped
    }

    private func broadcastOnQueue(_ event: TranscriptEvent) {
        latestEvent = event
        guard lifecycle == .running, clients.values.contains(where: \.isEventStream) else { return }

        let now = DispatchTime.now().uptimeNanoseconds
        guard let lastBroadcastUptimeNanoseconds else {
            deliverLatestSnapshot(at: now)
            return
        }
        let elapsed = now >= lastBroadcastUptimeNanoseconds
            ? now - lastBroadcastUptimeNanoseconds
            : minimumBroadcastIntervalNanoseconds
        if elapsed >= minimumBroadcastIntervalNanoseconds {
            pendingBroadcast?.cancel()
            pendingBroadcast = nil
            broadcastGeneration &+= 1
            deliverLatestSnapshot(at: now)
            return
        }
        guard pendingBroadcast == nil else { return }

        broadcastGeneration &+= 1
        let generation = broadcastGeneration
        let delay = minimumBroadcastIntervalNanoseconds - elapsed
        let work = DispatchWorkItem { [weak self] in
            guard let self, generation == self.broadcastGeneration else { return }
            self.pendingBroadcast = nil
            self.deliverLatestSnapshot(at: DispatchTime.now().uptimeNanoseconds)
        }
        pendingBroadcast = work
        queue.asyncAfter(deadline: .now() + .nanoseconds(Int(delay)), execute: work)
    }

    private func deliverLatestSnapshot(at uptime: UInt64) {
        guard lifecycle == .running, clients.values.contains(where: \.isEventStream) else { return }
        lastBroadcastUptimeNanoseconds = uptime
        broadcastDeliveryCount += 1
        let frame = OverlayEventEncoding.transcriptFrame(latestEvent)
        for client in clients.values where client.isEventStream {
            enqueueEvent(frame, for: client)
        }
    }


    private func startKeepaliveTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + keepaliveInterval, repeating: keepaliveInterval)
        timer.setEventHandler { [weak self] in self?.sendKeepalives() }
        keepaliveTimer = timer
        timer.resume()
    }

    private func accept(_ connection: NWConnection) {
        guard lifecycle == .running else {
            connection.cancel()
            return
        }
        let client = Client(connection: connection)
        clients[client.id] = client
        connection.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            if case .failed = state { self.remove(client) }
            if case .cancelled = state { self.remove(client) }
        }
        connection.start(queue: queue)
        receiveRequest(from: client)
    }

    private func receiveRequest(from client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) {
            [weak self, weak client] content, _, isComplete, error in
            guard let self, let client, self.clients[client.id] != nil else { return }
            if let content, !content.isEmpty { client.requestBuffer.append(content) }

            if let headerEnd = client.requestBuffer.range(of: Data("\r\n\r\n".utf8)) {
                guard headerEnd.lowerBound <= self.maximumRequestBytes else {
                    self.sendHeadersTooLarge(to: client)
                    return
                }
                self.route(Data(client.requestBuffer[..<headerEnd.lowerBound]), for: client)
                return
            }
            if client.requestBuffer.count > self.maximumRequestBytes {
                self.sendHeadersTooLarge(to: client)
            } else if error != nil || isComplete {
                self.sendResponse(
                    status: "400 Bad Request",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("Incomplete HTTP request.\n".utf8),
                    to: client
                )
            } else {
                self.receiveRequest(from: client)
            }
        }
    }

    private func route(_ headerData: Data, for client: Client) {
        guard !client.didRoute else { return }
        client.didRoute = true
        guard let header = String(data: headerData, encoding: .utf8),
              let requestLine = header.components(separatedBy: "\r\n").first
        else {
            sendBadRequest(to: client)
            return
        }
        let fields = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count == 3, fields[2].hasPrefix("HTTP/") else {
            sendBadRequest(to: client)
            return
        }
        guard fields[0] == "GET" else {
            sendResponse(
                status: "405 Method Not Allowed",
                contentType: "text/plain; charset=utf-8",
                body: Data("Only GET is supported.\n".utf8),
                additionalHeaders: ["Allow: GET"],
                to: client
            )
            return
        }

        let target = String(fields[1])
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? target
        switch path {
        case "/overlay":
            sendResponse(
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: Data(OverlayPage.html.utf8),
                additionalHeaders: [
                    "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
                ],
                to: client
            )
        case "/events":
            beginEventStream(for: client)
        case "/cohost-events":
            beginCoHostEventStream(for: client)
        case "/editor/state":
            sendEditorState(to: client)
        case "/avatar/sheet":
            sendAvatarSheet(to: client)
        case "/editor/update":
            handleEditorUpdate(target: target, for: client)
        case "/healthz":
            let health = OverlayHealthResponse(
                ok: true,
                port: port,
                clients: clients.values.filter(\.isEventStream).count,
                snapshot: OverlaySnapshot(event: latestEvent)
            )
            sendResponse(
                status: "200 OK",
                contentType: "application/json; charset=utf-8",
                body: OverlayEventEncoding.jsonData(health),
                to: client
            )
        default:
            sendResponse(
                status: "404 Not Found",
                contentType: "text/plain; charset=utf-8",
                body: Data("Not found.\n".utf8),
                to: client
            )
        }
    }

    private func handleEditorUpdate(target: String, for client: Client) {
        guard let components = URLComponents(string: "http://127.0.0.1\(target)") else {
            sendBadRequest(to: client)
            return
        }
        let values = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )
        guard let kind = values["target"] else {
            sendBadRequest(to: client)
            return
        }

        switch kind {
        case "caption":
            var style = latestEvent.overlayStyle
            if let value = finiteDouble(values["x"]) { style.positionX = value }
            if let value = finiteDouble(values["y"]) { style.positionY = value }
            if let value = finiteDouble(values["width"]) { style.captionWidth = value }
            if let value = Int(values["lines"] ?? "") { style.lineCount = value }
            if let value = Int(values["font"] ?? "") { style.fontSize = value }
            if let value = OverlayTextAlignment(rawValue: values["alignment"] ?? "") {
                style.alignment = value
            }
            if let value = finiteDouble(values["background"]) {
                style.backgroundOpacity = value
            }
            style = style.clamped
            latestEvent.overlayStyle = style
            broadcastOnQueue(latestEvent)
            editorUpdateHandler?(OverlayEditorUpdate(overlayStyle: style))
            sendEditorUpdateAccepted(to: client)

        case "cohost":
            var style = latestCoHostStyle
            if let value = finiteDouble(values["x"]) { style.positionX = value }
            if let value = finiteDouble(values["y"]) { style.positionY = value }
            if let value = finiteDouble(values["width"]) { style.width = value }
            if let value = finiteDouble(values["height"]) { style.height = value }
            if let value = finiteDouble(values["font"]) { style.fontSize = value }
            if let value = values["visible"].flatMap(Bool.init) { style.visible = value }
            style = CoHostStyle(
                positionX: style.positionX,
                positionY: style.positionY,
                width: style.width,
                height: style.height,
                fontSize: style.fontSize,
                visible: style.visible
            )
            latestCoHostStyle = style
            if let snapshot = latestCoHostSnapshot {
                broadcastCoHostOnQueue(snapshot, style: style)
            }
            editorUpdateHandler?(OverlayEditorUpdate(coHostStyle: style))
            sendEditorUpdateAccepted(to: client)

        case "avatar":
            var style = latestAvatarStyle
            if let zoneName = values["zone"] {
                guard zoneName == "chat" || zoneName == "host" else {
                    sendBadRequest(to: client)
                    return
                }
                let existing = zoneName == "chat" ? style.chatZone : style.hostZone
                let zone = AvatarZone(
                    x: finiteDouble(values["x"]) ?? existing.x,
                    y: finiteDouble(values["y"]) ?? existing.y,
                    width: finiteDouble(values["w"]) ?? existing.width,
                    height: finiteDouble(values["h"]) ?? existing.height,
                    enabled: values["enabled"].flatMap(Bool.init) ?? existing.enabled
                )
                if zoneName == "chat" { style.chatZone = zone } else { style.hostZone = zone }
            } else {
                if let value = finiteDouble(values["x"]) { style.homeX = value }
                if let value = finiteDouble(values["y"]) { style.homeY = value }
                if let value = finiteDouble(values["scale"]) { style.scale = value }
                if let value = values["enabled"].flatMap(Bool.init) { style.enabled = value }
                if let value = AvatarPlacement(rawValue: values["placement"] ?? "") {
                    style.placement = value
                }
            }
            style = style.clamped
            latestAvatarStyle = style
            broadcastAvatarOnQueue(style)
            editorUpdateHandler?(OverlayEditorUpdate(avatarStyle: style))
            sendEditorUpdateAccepted(to: client)

        default:
            sendBadRequest(to: client)
        }
    }

    private func sendAvatarSheet(to client: Client) {
        guard let avatarSheetPath,
              let sheet = try? AvatarSheetLoader.load(path: avatarSheetPath) else {
            sendResponse(
                status: "404 Not Found",
                contentType: "text/plain; charset=utf-8",
                body: Data("No sprite sheet is configured.\n".utf8),
                to: client
            )
            return
        }
        sendResponse(
            status: "200 OK",
            contentType: sheet.contentType,
            body: sheet.data,
            to: client
        )
    }

    private func finiteDouble(_ value: String?) -> Double? {
        guard let value, let number = Double(value), number.isFinite else { return nil }
        return number
    }

    private func sendEditorUpdateAccepted(to client: Client) {
        sendResponse(
            status: "204 No Content",
            contentType: "text/plain; charset=utf-8",
            body: Data(),
            to: client
        )
    }

    private func beginEventStream(for client: Client) {
        guard clients.values.filter(\.isAnyEventStream).count < maximumEventStreamClients else {
            sendResponse(
                status: "503 Service Unavailable",
                contentType: "text/plain; charset=utf-8",
                body: Data("The overlay client limit has been reached.\n".utf8),
                additionalHeaders: ["Retry-After: 2"],
                to: client
            )
            return
        }
        client.isEventStream = true
        let headers = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/event-stream; charset=utf-8",
            "Cache-Control: no-cache, no-store",
            "Connection: keep-alive",
            "X-Accel-Buffering: no",
            "X-Content-Type-Options: nosniff",
            "", "",
        ].joined(separator: "\r\n")
        var initial = Data(headers.utf8)
        initial.append(OverlayEventEncoding.transcriptFrame(latestEvent))
        if latestAvatarStyle.enabled {
            initial.append(OverlayEventEncoding.avatarFrame(latestAvatarStyle))
        }
        if let cohost = latestCoHostSnapshot {
            initial.append(OverlayEventEncoding.coHostFrame(cohost, style: latestCoHostStyle))
        }
        enqueueEvent(initial, for: client)
    }

    private func beginCoHostEventStream(for client: Client) {
        guard clients.values.filter(\.isAnyEventStream).count < maximumEventStreamClients else {
            sendResponse(
                status: "503 Service Unavailable",
                contentType: "text/plain; charset=utf-8",
                body: Data("The overlay client limit has been reached.\n".utf8),
                additionalHeaders: ["Retry-After: 2"],
                to: client
            )
            return
        }
        client.isCoHostEventStream = true
        let headers = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/event-stream; charset=utf-8",
            "Cache-Control: no-cache, no-store",
            "Connection: keep-alive",
            "X-Accel-Buffering: no",
            "X-Content-Type-Options: nosniff",
            "", "",
        ].joined(separator: "\r\n")
        var initial = Data(headers.utf8)
        if let cohost = latestCoHostSnapshot {
            initial.append(OverlayEventEncoding.coHostFrame(cohost, style: latestCoHostStyle))
        }
        enqueueEvent(initial, for: client)
    }

    private func broadcastCoHostOnQueue(_ snapshot: CoHostSnapshot, style: CoHostStyle) {
        latestCoHostSnapshot = snapshot
        latestCoHostStyle = style
        guard lifecycle == .running else { return }
        let frame = OverlayEventEncoding.coHostFrame(snapshot, style: style)
        for client in clients.values where client.isAnyEventStream {
            enqueueEvent(frame, for: client)
        }
    }

    private func sendEditorState(to client: Client) {
        let state = OverlayEditorState(
            overlayStyle: latestEvent.overlayStyle,
            coHostStyle: latestCoHostStyle,
            avatarStyle: latestAvatarStyle
        )
        sendResponse(
            status: "200 OK",
            contentType: "application/json; charset=utf-8",
            body: OverlayEventEncoding.jsonData(state),
            to: client
        )
    }

    private func broadcastAvatarOnQueue(_ style: AvatarStyle) {
        latestAvatarStyle = style
        guard lifecycle == .running else { return }
        let frame = OverlayEventEncoding.avatarFrame(style)
        for client in clients.values where client.isAnyEventStream {
            enqueueEvent(frame, for: client)
        }
    }

    private func sendBadRequest(to client: Client) {
        sendResponse(
            status: "400 Bad Request",
            contentType: "text/plain; charset=utf-8",
            body: Data("Malformed HTTP request.\n".utf8),
            to: client
        )
    }

    private func sendHeadersTooLarge(to client: Client) {
        sendResponse(
            status: "431 Request Header Fields Too Large",
            contentType: "text/plain; charset=utf-8",
            body: Data("Request headers are too large.\n".utf8),
            to: client
        )
    }

    private func sendResponse(
        status: String,
        contentType: String,
        body: Data,
        additionalHeaders: [String] = [],
        to client: Client
    ) {
        var headers = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
        ]
        headers.append(contentsOf: additionalHeaders)
        headers.append(contentsOf: ["", ""])
        var response = Data(headers.joined(separator: "\r\n").utf8)
        response.append(body)
        client.connection.send(content: response, completion: .contentProcessed {
            [weak self, weak client] _ in
            guard let self, let client else { return }
            self.remove(client)
        })
    }

    private func enqueueEvent(_ data: Data, for client: Client) {
        guard clients[client.id] != nil, client.isAnyEventStream else { return }
        if client.sendInFlight {
            client.pendingEvent = data
        } else {
            sendEvent(data, to: client)
        }
    }

    private func sendEvent(_ data: Data, to client: Client) {
        client.sendInFlight = true
        client.connection.send(content: data, completion: .contentProcessed {
            [weak self, weak client] error in
            guard let self, let client, self.clients[client.id] != nil else { return }
            client.sendInFlight = false
            if error != nil {
                self.remove(client)
            } else if let pending = client.pendingEvent {
                client.pendingEvent = nil
                self.sendEvent(pending, to: client)
            }
        })
    }

    private func sendKeepalives() {
        let frame = OverlayEventEncoding.keepaliveFrame()
        for client in clients.values
            where client.isAnyEventStream && !client.sendInFlight && client.pendingEvent == nil {
            sendEvent(frame, to: client)
        }
    }

    private func remove(_ client: Client) {
        guard clients.removeValue(forKey: client.id) != nil else { return }
        client.connection.stateUpdateHandler = nil
        client.connection.cancel()
    }
}

public struct OverlayEditorUpdate: Sendable {
    public let overlayStyle: OverlayStyle?
    public let coHostStyle: CoHostStyle?
    public let avatarStyle: AvatarStyle?

    public init(
        overlayStyle: OverlayStyle? = nil,
        coHostStyle: CoHostStyle? = nil,
        avatarStyle: AvatarStyle? = nil
    ) {
        self.overlayStyle = overlayStyle
        self.coHostStyle = coHostStyle
        self.avatarStyle = avatarStyle
    }
}

struct OverlayServerMetrics: Equatable, Sendable {
    let eventStreamClients: Int
    let broadcastDeliveries: Int
}

private struct OverlayHealthResponse: Encodable {
    let ok: Bool
    let port: UInt16
    let clients: Int
    let snapshot: OverlaySnapshot
}

enum OverlayEventEncoding {
    static func transcriptFrame(_ event: TranscriptEvent) -> Data {
        transcriptFrame(OverlaySnapshot(event: event))
    }

    static func transcriptFrame(_ snapshot: OverlaySnapshot) -> Data {
        var frame = Data("retry: 1000\nid: \(snapshot.revision)\nevent: transcript\ndata: ".utf8)
        frame.append(jsonData(snapshot))
        frame.append(Data("\n\n".utf8))
        return frame
    }

    static func coHostFrame(_ snapshot: CoHostSnapshot, style: CoHostStyle) -> Data {
        struct Payload: Encodable {
            let snapshot: CoHostSnapshot
            let style: CoHostStyle
        }
        var frame = Data("event: cohost\ndata: ".utf8)
        frame.append(jsonData(Payload(snapshot: snapshot, style: style)))
        frame.append(Data("\n\n".utf8))
        return frame
    }

    static func avatarFrame(_ style: AvatarStyle) -> Data {
        var frame = Data("event: avatar\ndata: ".utf8)
        frame.append(jsonData(style))
        frame.append(Data("\n\n".utf8))
        return frame
    }

    static func keepaliveFrame() -> Data { Data(": keepalive\n\n".utf8) }

    static func jsonData<Value: Encodable>(_ value: Value) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
    }
}

private struct OverlayEditorState: Encodable {
    let overlayStyle: OverlayStyle
    let coHostStyle: CoHostStyle
    let avatarStyle: AvatarStyle
}

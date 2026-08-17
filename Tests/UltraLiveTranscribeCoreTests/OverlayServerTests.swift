import Foundation
import XCTest
@testable import UltraLiveTranscribeCore

private actor CoHostStyleCapture {
    private var style: CoHostStyle?

    func store(_ style: CoHostStyle) {
        self.style = style
    }

    func value() -> CoHostStyle? {
        style
    }
}

final class OverlayServerTests: XCTestCase {
    func testTranscriptFrameUsesTheExactFiveFieldSnapshotContract() throws {
        let event = TranscriptEvent(
            revision: 42,
            state: .capturing,
            committed: "Full transcript that must stay private to the app",
            partial: "Full internal partial",
            displayText: "Full transcript that must stay private to the app Full internal partial",
            overlayCommitted: "Already stable",
            overlayPartial: "still arriving",
            overlayStyle: OverlayStyle(
                lineCount: 3,
                fontSize: 72,
                alignment: .trailing,
                backgroundOpacity: 0.25
            ),
            droppedAudio: 3,
            level: 0.4,
            message: "Catching up"
        )

        let frame = OverlayEventEncoding.transcriptFrame(event)
        let frameText = try XCTUnwrap(String(data: frame, encoding: .utf8))
        XCTAssertTrue(frameText.hasPrefix("retry: 1000\nid: 42\nevent: transcript\ndata: "))
        XCTAssertTrue(frameText.hasSuffix("\n\n"))

        let dataLine = try XCTUnwrap(
            frameText.components(separatedBy: "\n").first { $0.hasPrefix("data: ") }
        )
        let json = Data(dataLine.dropFirst("data: ".count).utf8)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["revision", "state", "committed", "partial", "style"])

        let decoded = try JSONDecoder().decode(OverlaySnapshot.self, from: json)
        XCTAssertEqual(decoded, OverlaySnapshot(event: event))
        XCTAssertEqual(decoded.committed, "Already stable")
        XCTAssertEqual(decoded.partial, "still arriving")
        XCTAssertEqual(decoded.style.fontSize, 72)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("must stay private"))
    }

    func testOverlayStyleClampsEveryNumericControl() {
        var style = OverlayStyle()
        style.lineCount = -9
        style.fontSize = 2_000
        style.backgroundOpacity = 7.5
        style.alignment = .leading

        let clamped = style.clamped
        XCTAssertEqual(clamped.lineCount, 1)
        XCTAssertEqual(clamped.fontSize, 96)
        XCTAssertEqual(clamped.backgroundOpacity, 0.8)
        XCTAssertEqual(clamped.alignment, .leading)
        XCTAssertEqual(OverlayStyle(backgroundOpacity: .infinity).backgroundOpacity, 0)
    }

    func testKeepaliveIsAValidSSEComment() {
        XCTAssertEqual(
            String(data: OverlayEventEncoding.keepaliveFrame(), encoding: .utf8),
            ": keepalive\n\n"
        )
    }

    func testOverlayIsTransparentSafeConfigurableAndReconnectable() {
        let html = OverlayPage.html

        XCTAssertTrue(html.contains("background: transparent !important"))
        XCTAssertTrue(html.contains("id=\"caption-viewport\""))
        XCTAssertTrue(html.contains("id=\"committed\""))
        XCTAssertTrue(html.contains("id=\"partial\""))
        XCTAssertTrue(html.contains("committed.textContent ="))
        XCTAssertTrue(html.contains("partial.textContent ="))
        XCTAssertTrue(html.contains("transcript.scrollHeight > viewport.clientHeight + 1"))
        XCTAssertTrue(html.contains("--caption-lines: 2"))
        XCTAssertTrue(html.contains("--caption-font-size: 60px"))
        XCTAssertTrue(html.contains("--caption-alignment: center"))
        XCTAssertTrue(html.contains("--caption-background-opacity: 0"))
        XCTAssertTrue(html.contains("clampNumber(style.lineCount, 1, 4, 2)"))
        XCTAssertTrue(html.contains("clampNumber(style.fontSize, 28, 96, 60)"))
        XCTAssertTrue(html.contains("clampNumber(style.backgroundOpacity, 0, 0.8, 0)"))
        XCTAssertTrue(html.contains("leading: \"left\""))
        XCTAssertTrue(html.contains("trailing: \"right\""))
        XCTAssertTrue(html.contains("applyStyle(snapshot.style)"))
        XCTAssertTrue(html.contains("new EventSource(\"/events\")"))
        XCTAssertTrue(html.contains("source.addEventListener(\"open\""))
        XCTAssertTrue(html.contains("revision = -1"))
        XCTAssertTrue(html.contains("text-shadow:"))
        XCTAssertFalse(html.contains("innerHTML"))
        XCTAssertFalse(html.contains("@keyframes"))
        XCTAssertFalse(html.contains("animation:"))
        XCTAssertFalse(html.contains("transition:"))
        XCTAssertFalse(html.contains("https://"))
        XCTAssertTrue(html.contains("OBS OVERLAY EDITOR"))
        XCTAssertTrue(html.contains("new URLSearchParams(window.location.search)"))
        XCTAssertTrue(html.contains("/editor/update?"))
        XCTAssertTrue(html.contains("--cohost-width: 300px"))
        XCTAssertTrue(html.contains("--cohost-height: 96px"))
        XCTAssertTrue(html.contains("--cohost-font-size: 12.5px"))
        XCTAssertTrue(html.contains("id=\"editor-cohost-width\""))
        XCTAssertTrue(html.contains("id=\"editor-cohost-height\""))
        XCTAssertTrue(html.contains("id=\"editor-cohost-font\""))
        XCTAssertTrue(html.contains("id=\"editor-cohost-width\" type=\"range\" min=\"180\" max=\"1280\""))
        XCTAssertTrue(html.contains("id=\"editor-cohost-height\" type=\"range\" min=\"60\" max=\"720\""))
        XCTAssertTrue(html.contains("id=\"editor-cohost-font\" type=\"range\" min=\"10\" max=\"120\""))
        XCTAssertTrue(html.contains("clampNumber(style.width, 180, 1280, 300)"))
        XCTAssertTrue(html.contains("clampNumber(style.height, 60, 720, 96)"))
        XCTAssertTrue(html.contains("clampNumber(style.fontSize, 10, 120, 12.5)"))
        XCTAssertTrue(html.contains("id=\"cohost-topic\""))
        XCTAssertFalse(html.contains("id=\"cohost-summary\""))
        XCTAssertFalse(html.contains("id=\"cohost-question\""))
        XCTAssertFalse(html.contains("cohostSummary"))
        XCTAssertFalse(html.contains("cohostQuestion"))
        XCTAssertTrue(html.contains(".cohost-copy[data-content-count=\"1\"]"))
        XCTAssertTrue(html.contains("field.hidden = !field.textContent"))
        XCTAssertTrue(html.contains("-webkit-line-clamp: 8"))
        XCTAssertTrue(html.contains("cohostPanel.classList.toggle(\"has-content\", hasContent)"))
    }

    func testPublicURLsUseTheFixedLoopbackContract() {
        let server = OverlayServer(port: 18_765)

        XCTAssertEqual(server.overlayURL.absoluteString, "http://127.0.0.1:18765/overlay")
        XCTAssertEqual(server.healthURL.absoluteString, "http://127.0.0.1:18765/healthz")
        XCTAssertEqual(OverlayServer.defaultHost, "127.0.0.1")
        XCTAssertEqual(OverlayServer.defaultPort, 7_357)
        XCTAssertEqual(OverlayServer().overlayURL.absoluteString, "http://127.0.0.1:7357/overlay")
    }

    func testLiveHTTPRoutesHeadersAndImmediateSSESnapshot() async throws {
        let port = UInt16.random(in: 30_000...39_999)
        let initial = TranscriptEvent(
            revision: 7,
            state: .capturing,
            committed: "A complete internal transcript",
            partial: "internal partial",
            overlayCommitted: "A committed phrase",
            overlayPartial: "and a partial",
            overlayStyle: OverlayStyle(lineCount: 2, fontSize: 64, alignment: .center)
        )
        let server = OverlayServer(port: port, keepaliveInterval: 60)

        do {
            try await server.start(initial: initial)

            let (overlayData, overlayResponse) = try await URLSession.shared.data(from: server.overlayURL)
            let overlayHTTP = try XCTUnwrap(overlayResponse as? HTTPURLResponse)
            XCTAssertEqual(overlayHTTP.statusCode, 200)
            XCTAssertEqual(overlayHTTP.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            XCTAssertEqual(overlayHTTP.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
            let policy = try XCTUnwrap(overlayHTTP.value(forHTTPHeaderField: "Content-Security-Policy"))
            XCTAssertTrue(policy.contains("default-src 'none'"))
            XCTAssertTrue(policy.contains("connect-src 'self'"))
            XCTAssertNil(overlayHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
            XCTAssertTrue(String(decoding: overlayData, as: UTF8.self).contains("new EventSource"))

            let (healthData, healthResponse) = try await URLSession.shared.data(from: server.healthURL)
            let healthHTTP = try XCTUnwrap(healthResponse as? HTTPURLResponse)
            XCTAssertEqual(healthHTTP.statusCode, 200)
            XCTAssertEqual(healthHTTP.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            XCTAssertEqual(healthHTTP.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
            XCTAssertNil(healthHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
            let health = try XCTUnwrap(JSONSerialization.jsonObject(with: healthData) as? [String: Any])
            XCTAssertEqual(health["ok"] as? Bool, true)
            XCTAssertEqual(health["port"] as? Int, Int(port))
            let healthSnapshot = try XCTUnwrap(health["snapshot"] as? [String: Any])
            XCTAssertEqual(Set(healthSnapshot.keys), ["revision", "state", "committed", "partial", "style"])

            let oldHealthURL = URL(string: "http://127.0.0.1:\(port)/health")!
            let (_, oldHealthResponse) = try await URLSession.shared.data(from: oldHealthURL)
            XCTAssertEqual((oldHealthResponse as? HTTPURLResponse)?.statusCode, 404)

            var postRequest = URLRequest(url: server.overlayURL)
            postRequest.httpMethod = "POST"
            let (_, postResponse) = try await URLSession.shared.data(for: postRequest)
            let postHTTP = try XCTUnwrap(postResponse as? HTTPURLResponse)
            XCTAssertEqual(postHTTP.statusCode, 405)
            XCTAssertEqual(postHTTP.value(forHTTPHeaderField: "Allow"), "GET")

            let missingURL = URL(string: "http://127.0.0.1:\(port)/missing")!
            let (_, missingResponse) = try await URLSession.shared.data(from: missingURL)
            XCTAssertEqual((missingResponse as? HTTPURLResponse)?.statusCode, 404)

            var eventRequest = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/events")!)
            eventRequest.timeoutInterval = 3
            let (bytes, eventResponse) = try await URLSession.shared.bytes(for: eventRequest)
            let eventHTTP = try XCTUnwrap(eventResponse as? HTTPURLResponse)
            XCTAssertEqual(eventHTTP.statusCode, 200)
            XCTAssertEqual(eventHTTP.value(forHTTPHeaderField: "Content-Type"), "text/event-stream; charset=utf-8")
            XCTAssertEqual(eventHTTP.value(forHTTPHeaderField: "Cache-Control"), "no-cache, no-store")
            XCTAssertEqual(eventHTTP.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
            XCTAssertNil(eventHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))

            var lines = bytes.lines.makeAsyncIterator()
            var received: OverlaySnapshot?
            while let line = try await lines.next() {
                guard line.hasPrefix("data: ") else { continue }
                received = try JSONDecoder().decode(
                    OverlaySnapshot.self,
                    from: Data(line.dropFirst("data: ".count).utf8)
                )
                break
            }
            XCTAssertEqual(received, OverlaySnapshot(event: initial))

            var update = initial
            update.revision = 8
            update.overlayPartial = "and a newer partial"
            update.overlayStyle = OverlayStyle(
                lineCount: 4,
                fontSize: 80,
                alignment: .leading,
                backgroundOpacity: 0.4
            )
            await server.broadcast(update)

            var broadcast: OverlaySnapshot?
            while let line = try await lines.next() {
                guard line.hasPrefix("data: ") else { continue }
                broadcast = try JSONDecoder().decode(
                    OverlaySnapshot.self,
                    from: Data(line.dropFirst("data: ".count).utf8)
                )
                break
            }
            XCTAssertEqual(broadcast, OverlaySnapshot(event: update))

            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    func testOverlayEditorUpdatesCaptionStyleThroughLoopbackRoute() async throws {
        let port = UInt16.random(in: 45_000...49_999)
        let initial = TranscriptEvent(
            revision: 3,
            state: .capturing,
            overlayStyle: OverlayStyle()
        )
        let server = OverlayServer(port: port, keepaliveInterval: 60)

        do {
            try await server.start(initial: initial)
            let editorURL = URL(string: "http://127.0.0.1:\(port)/editor/update?target=caption&x=0.23&y=0.67&width=0.55&lines=3&font=72&alignment=leading&background=0.25")!
            let (_, response) = try await URLSession.shared.data(from: editorURL)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(http.statusCode, 204)

            let updated = await server.snapshot()
            XCTAssertEqual(updated.overlayStyle.positionX, 0.23, accuracy: 0.0001)
            XCTAssertEqual(updated.overlayStyle.positionY, 0.67, accuracy: 0.0001)
            XCTAssertEqual(updated.overlayStyle.captionWidth, 0.55, accuracy: 0.0001)
            XCTAssertEqual(updated.overlayStyle.lineCount, 3)
            XCTAssertEqual(updated.overlayStyle.fontSize, 72)
            XCTAssertEqual(updated.overlayStyle.alignment, .leading)
            XCTAssertEqual(updated.overlayStyle.backgroundOpacity, 0.25, accuracy: 0.0001)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    func testOverlayEditorUpdatesCoHostPanelSizeThroughLoopbackRoute() async throws {
        let port = UInt16.random(in: 45_000...49_999)
        let initial = TranscriptEvent(revision: 3, state: .capturing)
        let server = OverlayServer(port: port, keepaliveInterval: 60)
        let capture = CoHostStyleCapture()
        server.setEditorUpdateHandler { update in
            if let style = update.coHostStyle {
                Task { await capture.store(style) }
            }
        }

        do {
            try await server.start(initial: initial)
            let editorURL = URL(string: "http://127.0.0.1:\(port)/editor/update?target=cohost&x=0.23&y=0.67&width=520&height=155&font=21.5&visible=false")!
            let (_, response) = try await URLSession.shared.data(from: editorURL)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(http.statusCode, 204)

            var updated: CoHostStyle?
            for _ in 0..<20 {
                updated = await capture.value()
                if updated != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let style = try XCTUnwrap(updated)
            XCTAssertEqual(style.positionX, 0.23, accuracy: 0.0001)
            XCTAssertEqual(style.positionY, 0.67, accuracy: 0.0001)
            XCTAssertEqual(style.width, 520, accuracy: 0.0001)
            XCTAssertEqual(style.height, 155, accuracy: 0.0001)
            XCTAssertEqual(style.fontSize, 21.5, accuracy: 0.0001)
            XCTAssertFalse(style.visible)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    func testEditorStateRestoresPersistedStylesWithoutCoHostSnapshot() async throws {
        let port = UInt16.random(in: 45_000...49_999)
        let savedStyle = CoHostStyle(
            positionX: 0.23,
            positionY: 0.67,
            width: 520,
            height: 155,
            fontSize: 21.5,
            visible: false
        )
        let server = OverlayServer(port: port, keepaliveInterval: 60)

        do {
            try await server.start(
                initial: TranscriptEvent(revision: 3, state: .capturing),
                coHostStyle: savedStyle
            )

            let editorStateURL = URL(string: "http://127.0.0.1:\(port)/editor/state")!
            let (data, response) = try await URLSession.shared.data(from: editorStateURL)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

            struct Payload: Decodable {
                let overlayStyle: OverlayStyle
                let coHostStyle: CoHostStyle
            }
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            XCTAssertEqual(payload.coHostStyle, savedStyle)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    func testRequestHeadersAreCappedAtEightKiB() async throws {
        let port = UInt16.random(in: 40_000...44_999)
        let server = OverlayServer(port: port, keepaliveInterval: 60)

        do {
            try await server.start()
            var request = URLRequest(url: server.overlayURL)
            request.setValue(String(repeating: "x", count: 9_000), forHTTPHeaderField: "X-Oversized")
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 431)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    func testPortConflictFailsStartupWithAnActionableError() async throws {
        let port = UInt16.random(in: 20_000...24_999)
        let first = OverlayServer(port: port, keepaliveInterval: 60)
        let second = OverlayServer(port: port, keepaliveInterval: 60)

        do {
            try await first.start()
            do {
                try await second.start()
                XCTFail("A second server must not share the overlay port")
            } catch {
                let message = error.localizedDescription
                XCTAssertTrue(message.contains(String(port)))
                XCTAssertTrue(message.localizedCaseInsensitiveContains("port") || message.contains("bind"))
            }
            await second.stop()
            await first.stop()
        } catch {
            await second.stop()
            await first.stop()
            throw error
        }
    }

    func testNinthEventStreamClientIsRejected() async throws {
        let port = UInt16.random(in: 45_000...49_999)
        let server = OverlayServer(port: port, keepaliveInterval: 60)
        var leases: [EventStreamLease] = []

        do {
            try await server.start()
            let request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/events")!)

            for _ in 0..<8 {
                let session = URLSession(configuration: .ephemeral)
                let (bytes, response) = try await session.bytes(for: request)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                leases.append(EventStreamLease(session: session, bytes: bytes))
            }
            let metrics = await server.metrics()
            XCTAssertEqual(metrics.eventStreamClients, 8)

            let rejectedSession = URLSession(configuration: .ephemeral)
            let (_, rejectedResponse) = try await rejectedSession.bytes(for: request)
            XCTAssertEqual((rejectedResponse as? HTTPURLResponse)?.statusCode, 503)
            rejectedSession.invalidateAndCancel()

            leases.forEach { $0.session.invalidateAndCancel() }
            leases.removeAll()
            await server.stop()
        } catch {
            leases.forEach { $0.session.invalidateAndCancel() }
            await server.stop()
            throw error
        }
    }

    func testRapidUpdatesCoalesceToTheLatestSnapshotAtTenHertz() async throws {
        let port = UInt16.random(in: 25_000...29_999)
        let server = OverlayServer(port: port, keepaliveInterval: 60)
        let session = URLSession(configuration: .ephemeral)

        do {
            try await server.start()
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/events")!)
            request.timeoutInterval = 3
            let (bytes, response) = try await session.bytes(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

            for revision in 1...20 {
                await server.broadcast(TranscriptEvent(
                    revision: revision,
                    state: .capturing,
                    overlayPartial: "word \(revision)"
                ))
            }

            try await Task.sleep(for: .milliseconds(220))
            let metrics = await server.metrics()
            XCTAssertEqual(metrics.broadcastDeliveries, 2)
            let latest = await server.snapshot()
            XCTAssertEqual(latest.revision, 20)

            var iterator = bytes.lines.makeAsyncIterator()
            var revisions: [Int] = []
            while revisions.count < 3, let line = try await iterator.next() {
                guard line.hasPrefix("data: ") else { continue }
                let snapshot = try JSONDecoder().decode(
                    OverlaySnapshot.self,
                    from: Data(line.dropFirst("data: ".count).utf8)
                )
                revisions.append(snapshot.revision)
            }
            XCTAssertEqual(revisions, [0, 1, 20])

            session.invalidateAndCancel()
            await server.stop()
        } catch {
            session.invalidateAndCancel()
            await server.stop()
            throw error
        }
    }

    func testLiveHeartbeatArrivesAsAnSSEComment() async throws {
        let port = UInt16.random(in: 50_000...54_999)
        let server = OverlayServer(port: port, keepaliveInterval: 1)
        let session = URLSession(configuration: .ephemeral)

        do {
            try await server.start()
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/events")!)
            request.timeoutInterval = 3
            let (bytes, response) = try await session.bytes(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

            var iterator = bytes.lines.makeAsyncIterator()
            var receivedInitialSnapshot = false
            var receivedHeartbeat = false
            while let line = try await iterator.next() {
                if line.hasPrefix("data: ") { receivedInitialSnapshot = true }
                if line == ": keepalive" {
                    receivedHeartbeat = true
                    break
                }
            }
            XCTAssertTrue(receivedInitialSnapshot)
            XCTAssertTrue(receivedHeartbeat)

            session.invalidateAndCancel()
            await server.stop()
        } catch {
            session.invalidateAndCancel()
            await server.stop()
            throw error
        }
    }
}

private struct EventStreamLease {
    let session: URLSession
    let bytes: URLSession.AsyncBytes
}

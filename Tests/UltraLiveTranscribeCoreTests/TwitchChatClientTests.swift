import Foundation
import XCTest
@testable import UltraLiveTranscribeCore

final class TwitchChatClientTests: XCTestCase {
    func testDeviceFlowRequestsScopeAndStoresReturnedTokens() async throws {
        let stub = TwitchURLProtocolState(responses: [
            "/oauth2/device": [
                .init(
                    status: 200,
                    body: """
                    {
                      "device_code": "device-code",
                      "expires_in": 1800,
                      "interval": 5,
                      "user_code": "ABCD-EFGH",
                      "verification_uri": "https://www.twitch.tv/activate"
                    }
                    """
                )
            ],
            "/oauth2/token": [
                .init(
                    status: 200,
                    body: """
                    {
                      "access_token": "access-token",
                      "expires_in": 14400,
                      "refresh_token": "refresh-token",
                      "scope": ["user:write:chat"],
                      "token_type": "bearer"
                    }
                    """
                )
            ]
        ])
        TwitchURLProtocol.state = stub
        defer { TwitchURLProtocol.state = nil }

        let session = makeStubSession()
        let client = TwitchChatClient(
            session: session,
            oauthBaseURL: URL(string: "https://oauth.test/oauth2")!,
            apiBaseURL: URL(string: "https://api.test/helix")!
        )

        let authorization = try await client.beginDeviceAuthorization(clientID: "client-id")
        XCTAssertEqual(authorization.userCode, "ABCD-EFGH")
        let tokens = try await client.pollDeviceAuthorization(
            clientID: "client-id",
            deviceCode: authorization.deviceCode
        )
        XCTAssertEqual(tokens.accessToken, "access-token")
        XCTAssertEqual(tokens.refreshToken, "refresh-token")

        let requests = stub.requests
        XCTAssertEqual(requests.count, 2)
        let deviceBody = try XCTUnwrap(stub.requestBodies[0]).formBody
        XCTAssertEqual(deviceBody["client_id"], "client-id")
        XCTAssertEqual(deviceBody["scopes"], "user:write:chat")
        let tokenBody = try XCTUnwrap(stub.requestBodies[1]).formBody
        XCTAssertEqual(tokenBody["client_id"], "client-id")
        XCTAssertEqual(tokenBody["scopes"], "user:write:chat")
        XCTAssertEqual(tokenBody["device_code"], "device-code")
    }

    func testSendChatMessageUsesHelixBodyAndReadsStructuredDropReason() async throws {
        let stub = TwitchURLProtocolState(responses: [
            "/helix/chat/messages": [
                .init(
                    status: 200,
                    body: """
                    {
                      "data": [
                        {
                          "message_id": "message-id",
                          "is_sent": false,
                          "drop_reason": {
                            "code": "slow_mode",
                            "message": "The channel is in slow mode"
                          }
                        }
                      ]
                    }
                    """
                )
            ]
        ])
        TwitchURLProtocol.state = stub
        defer { TwitchURLProtocol.state = nil }

        let client = TwitchChatClient(
            session: makeStubSession(),
            oauthBaseURL: URL(string: "https://oauth.test/oauth2")!,
            apiBaseURL: URL(string: "https://api.test/helix")!
        )

        do {
            try await client.sendChatMessage(
                broadcasterID: "broadcaster-id",
                senderID: "sender-id",
                message: "A question for chat?",
                accessToken: "access-token",
                clientID: "client-id"
            )
            XCTFail("Expected Twitch's structured drop reason to be surfaced")
        } catch let error as TwitchAPIError {
            XCTAssertEqual(
                error,
                .messageDropped("slow_mode: The channel is in slow mode")
            )
        }

        let request = try XCTUnwrap(stub.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Client-Id"), "client-id")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer access-token")
        let body = try XCTUnwrap(stub.requestBodies.first ?? nil)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(json["broadcaster_id"], "broadcaster-id")
        XCTAssertEqual(json["sender_id"], "sender-id")
        XCTAssertEqual(json["message"], "A question for chat?")
    }

    private func makeStubSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TwitchURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class TwitchURLProtocol: URLProtocol {
    nonisolated(unsafe) static var state: TwitchURLProtocolState?

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let state = Self.state,
              let response = state.nextResponse(for: request),
              let url = request.url,
              let httpResponse = HTTPURLResponse(
                  url: url,
                  statusCode: response.status,
                  httpVersion: "HTTP/1.1",
                  headerFields: ["Content-Type": "application/json"]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class TwitchURLProtocolState: @unchecked Sendable {
    struct Response: Sendable {
        let status: Int
        let data: Data

        init(status: Int, body: String) {
            self.status = status
            self.data = Data(body.utf8)
        }
    }

    private let lock = NSLock()
    private var responses: [String: [Response]]
    private(set) var requests: [URLRequest] = []
    private(set) var requestBodies: [Data?] = []

    init(responses: [String: [Response]]) {
        self.responses = responses
    }

    func nextResponse(for request: URLRequest) -> Response? {
        lock.lock()
        defer { lock.unlock() }
        requests.append(request)
        requestBodies.append(request.httpBody ?? request.httpBodyStream.map(Self.read))
        guard let path = request.url?.path,
              var pathResponses = responses[path],
              !pathResponses.isEmpty else {
            return nil
        }
        let response = pathResponses.removeFirst()
        responses[path] = pathResponses
        return response
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private extension Data {
    var formBody: [String: String] {
        String(decoding: self, as: UTF8.self)
            .split(separator: "&")
            .reduce(into: [:]) { result, pair in
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { return }
                let key = parts[0].removingPercentEncoding ?? parts[0]
                let value = parts[1].removingPercentEncoding ?? parts[1]
                result[key] = value
            }
    }
}

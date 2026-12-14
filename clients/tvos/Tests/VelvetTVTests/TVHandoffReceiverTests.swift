import XCTest
@testable import Velvet

@MainActor
final class TVHandoffReceiverTests: XCTestCase {
    func testClaimUsesExactStreamAndWaitsForPlaybackAtSenderPosition() async throws {
        let fixture = ReceiverFixture()
        let receiver = fixture.receiver
        fixture.activate()
        try await eventually { receiver.incoming != nil }
        let item = try XCTUnwrap(receiver.incoming)
        XCTAssertEqual(item.id, fixture.server.id)
        XCTAssertEqual(item.target, PlayTarget(mediaId: 12, type: .show, season: 0, episode: 4))
        XCTAssertEqual(item.profileId, "phone-profile")
        XCTAssertEqual(item.positionMs, 12_345)
        XCTAssertEqual(item.stream.url.absoluteString, fixture.settings.syncUrl + "/stream/0123456789abcdef")
        XCTAssertEqual(item.stream.headers, ["Authorization": "Bearer fixture-token"])
        XCTAssertEqual(item.stream.title, "Sample 2160p DV")
        XCTAssertEqual(item.stream.bingeGroup, "example")
        XCTAssertEqual(fixture.server.presence.first?["profileId"] as? String, "tv-profile")

        receiver.report(id: item.id, positionMs: 0, playing: true, seekPending: false)
        receiver.report(id: item.id, positionMs: 12_345, playing: true, seekPending: true)
        receiver.report(id: item.id, positionMs: 12_445, playing: false, seekPending: false)
        receiver.report(id: item.id, positionMs: 12_545, playing: true, seekPending: false)
        let checks = fixture.server.count("status")
        try await eventually { fixture.server.count("status") > checks }
        XCTAssertNil(receiver.startedID)
        XCTAssertEqual(fixture.server.count("ack"), 0)
        receiver.report(id: item.id, positionMs: 12_845, playing: true, seekPending: false)
        try await eventually { receiver.startedID == item.id && fixture.server.presence.count == 2 }
        XCTAssertEqual(fixture.server.acks, ["started"])
        XCTAssertEqual(fixture.server.presence.last?["available"] as? Bool, false)
        XCTAssertEqual(receiver.incoming, item)
        XCTAssertEqual(fixture.server.count("claim"), 1)
        receiver.dismiss(id: item.id)
        try await eventually { fixture.server.presence.count == 3 }
        XCTAssertNil(receiver.startedID)
        XCTAssertNil(receiver.incoming)
        XCTAssertEqual(fixture.server.acks, ["started"])
        fixture.deactivate()
    }

    func testPhoneCancellationStopsPendingPlayerEvenAfterTransientStatusFailure() async throws {
        let fixture = ReceiverFixture()
        fixture.server.failFirstStatus = true
        fixture.activate()
        try await eventually { fixture.receiver.incoming != nil }
        XCTAssertEqual(fixture.server.count("claim"), 1)
        XCTAssertGreaterThanOrEqual(fixture.server.count("status"), 2)
        fixture.server.cancel()
        try await eventually { fixture.receiver.incoming == nil }
        XCTAssertNil(fixture.receiver.startedID)
        XCTAssertTrue(fixture.server.acks.isEmpty)
        fixture.deactivate()
    }

    func testRejectsUntrustedPlaybackPathBeforeOpeningPlayer() async throws {
        let fixture = ReceiverFixture()
        fixture.server.path = "https://example.org/stream/0123456789abcdef"
        fixture.activate()
        try await eventually { fixture.server.acks == ["failed"] }
        XCTAssertNil(fixture.receiver.incoming)
        XCTAssertEqual(fixture.server.count("status"), 0)
        fixture.deactivate()
    }

    func testDroppedRejectionRetriesWithoutStartingPlayback() async throws {
        let fixture = ReceiverFixture()
        fixture.server.failFirstAck = true
        fixture.activate()
        try await eventually { fixture.receiver.incoming != nil }
        fixture.receiver.fail(id: fixture.server.id)
        try await eventually { fixture.server.acks == ["failed", "failed"] }
        XCTAssertNil(fixture.receiver.incoming)
        XCTAssertNil(fixture.receiver.startedID)
        fixture.deactivate()
    }

    func testBackgroundClearsUnconfirmedPlaybackAndRejectsStalePlayerReports() async throws {
        let fixture = ReceiverFixture()
        fixture.activate()
        try await eventually { fixture.receiver.incoming != nil }
        fixture.deactivate()
        fixture.receiver.report(id: fixture.server.id, positionMs: 12_345, playing: true, seekPending: false)
        fixture.receiver.report(id: fixture.server.id, positionMs: 13_345, playing: true, seekPending: false)
        try await eventually { fixture.server.presence.last?["available"] as? Bool == false }
        XCTAssertNil(fixture.receiver.incoming)
        XCTAssertNil(fixture.receiver.startedID)
        XCTAssertTrue(fixture.server.acks.isEmpty)
    }

    func testCanRejectUnavailableProfileAndRotateSessionOnForeground() async throws {
        let fixture = ReceiverFixture()
        fixture.activate()
        try await eventually { fixture.receiver.incoming != nil }
        fixture.receiver.fail(id: fixture.server.id)
        try await eventually { fixture.server.acks == ["failed"] }
        XCTAssertNil(fixture.receiver.incoming)
        fixture.deactivate()
        try await eventually { fixture.server.presence.count == 2 }
        fixture.activate()
        try await eventually { fixture.server.presence.count == 3 }
        let events = fixture.server.presence
        XCTAssertEqual(events.compactMap { $0["available"] as? Bool }, [true, false, true])
        let sessions = events.compactMap { $0["sessionId"] as? String }
        XCTAssertEqual(sessions.first, sessions.dropFirst().first)
        XCTAssertNotEqual(sessions.first, sessions.last)
        let ids = events.compactMap { $0["deviceId"] as? String }
        XCTAssertEqual(Set(ids).count, 1)
        XCTAssertNotNil(ids.first.flatMap(UUID.init(uuidString:)))
        let sequence = events.compactMap { $0["sequence"] as? Int }
        XCTAssertEqual(Set(sequence).count, 3)
        XCTAssertEqual(sequence, sequence.sorted())
        fixture.deactivate()
    }

    private func eventually(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            guard ContinuousClock.now < deadline else { throw ReceiverTestError.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private enum ReceiverTestError: Error { case timeout }
}

@MainActor
private final class ReceiverFixture {
    let settings: SettingsStore
    let receiver: TVHandoffReceiverService
    let server = HandoffTestServer()

    init() {
        let defaults = UserDefaults(suiteName: server.id)!
        settings = SettingsStore(defaults: defaults)
        settings.setBackendUrl("https://" + server.host)
        settings.syncToken = "fixture-token"
        settings.activeProfileId = "tv-profile"
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HandoffURLProtocol.self]
        receiver = TVHandoffReceiverService(defaults: defaults, session: URLSession(configuration: config),
                                            pollInterval: .milliseconds(20))
        HandoffURLProtocol.register(server)
    }

    func activate() { receiver.update(active: true, settings: settings) }
    func deactivate() { receiver.update(active: false, settings: settings) }

    deinit {
        HandoffURLProtocol.unregister(server)
        UserDefaults.standard.removePersistentDomain(forName: server.id)
    }
}

private final class HandoffTestServer {
    let id = UUID().uuidString
    var host: String { id.lowercased() + ".example.com" }
    var path = "/stream/0123456789abcdef"
    var failFirstStatus = false
    var failFirstAck = false
    private let lock = NSLock()
    private var requests: [String: [[String: Any]]] = [:]
    private var state = "claimed"
    var presence: [[String: Any]] { lock.withLock { requests["presence"] ?? [] } }
    var acks: [String] { lock.withLock { requests["ack"]?.compactMap { $0["state"] as? String } ?? [] } }
    func count(_ endpoint: String) -> Int { lock.withLock { requests[endpoint]?.count ?? 0 } }
    func cancel() { lock.withLock { state = "cancelled" } }

    func respond(to request: URLRequest) throws -> Data {
        let url = request.url!
        let endpoint = url.lastPathComponent
        var body: [String: Any] = [:]
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            body = try JSONSerialization.jsonObject(with: stream) as! [String: Any]
        } else if let data = request.httpBody {
            body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        }
        return try lock.withLock {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-token")
            XCTAssertEqual(request.httpMethod, endpoint == "status" ? "GET" : "POST")
            requests[endpoint, default: []].append(body)
            var response: [String: Any] = ["protocolVersion": 2]
            let expiry = Int(Date().timeIntervalSince1970 * 1_000) + 120_000
            switch url.path {
            case "/handoff/presence":
                response["accepted"] = true
                response["expiresAt"] = expiry
            case "/handoff/v2/claim":
                XCTAssertEqual(body["deviceId"] as? String, requests["presence"]?.last?["deviceId"] as? String)
                XCTAssertEqual(body["sessionId"] as? String, requests["presence"]?.last?["sessionId"] as? String)
                if requests[endpoint]?.count == 1 {
                    response["handoff"] = ["id": id, "type": "show", "mediaId": 12, "season": 0, "episode": 4,
                        "profileId": "phone-profile", "positionMs": 12_345, "playbackPath": path, "expiresAt": expiry,
                        "sourceHint": ["streamId": "0123456789abcdef", "title": "Sample 2160p DV",
                                       "sourceName": "Velvet", "bingeGroup": "example"]] as [String: Any]
                } else { response["handoff"] = NSNull() }
            case "/handoff/v2/status":
                if failFirstStatus && requests[endpoint]?.count == 1 { throw URLError(.timedOut) }
                XCTAssertEqual(url.query, "id=" + id)
                response["id"] = id
                response["state"] = state
                response["expiresAt"] = expiry
            case "/handoff/v2/ack":
                if failFirstAck && requests[endpoint]?.count == 1 { throw URLError(.timedOut) }
                XCTAssertEqual(body["id"] as? String, id)
                XCTAssertEqual(body["sessionId"] as? String, requests["presence"]?.last?["sessionId"] as? String)
                state = body["state"] as! String
                response["accepted"] = true
                response["status"] = ["protocolVersion": 2, "id": id, "state": state, "expiresAt": expiry] as [String: Any]
            default:
                throw URLError(.badURL)
            }
            return try JSONSerialization.data(withJSONObject: response)
        }
    }
}

private final class HandoffURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var servers = [String: HandoffTestServer]()
    static func register(_ server: HandoffTestServer) { lock.withLock { servers[server.host] = server } }
    static func unregister(_ server: HandoffTestServer) { lock.withLock { servers[server.host] = nil } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let url = request.url!
            guard let server = Self.lock.withLock({ Self.servers[url.host ?? ""] }) else { throw URLError(.cancelled) }
            let data = try server.respond(to: request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200,
                httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

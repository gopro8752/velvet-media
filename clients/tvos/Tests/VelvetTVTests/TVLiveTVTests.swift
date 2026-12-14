import XCTest
@testable import Velvet

@MainActor
final class TVLiveTVTests: XCTestCase {
    private let origin = "https://tv-fixture.invalid"

    private func makeClient(_ route: String) -> LiveTVClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TVLiveFixtureProtocol.self]
        let connection = LiveConnection(baseUrl: origin + "/" + route, syncUrl: origin, token: "fixture")
        return LiveTVClient(configuration: { connection }, session: URLSession(configuration: configuration))
    }

    func testFairPlaySessionUsesAppleBridgeAndScopedKeyReferences() async throws {
        // Exercise descriptor decoding on both targets without starting a CDM.
        let client = makeClient("fairplay")
        let session = try await client.tune(channelID: "one")
        let configuration = try XCTUnwrap(session.fairPlay)
        XCTAssertEqual(session.playbackURL.absoluteString, origin + "/live/streams/lease/index.m3u8")
        XCTAssertEqual(configuration.certificateURL.absoluteString, origin + "/live/cert/lease")
        XCTAssertEqual(configuration.licenseURL.absoluteString, origin + "/live/drm/lease")
        let key = try XCTUnwrap(LiveFairPlayKey(identifier: "skd://velvet/ref-1?ContentId=fixture%2B1"))
        XCTAssertEqual(key.reference, "ref-1")
        XCTAssertEqual(key.contentIdentifier, Data("fixture%2B1".utf8))
        await client.release(session)
    }

    #if targetEnvironment(simulator)
    func testSimulatorKeepsGuideAndProgramDetailsForProtectedChannel() async throws {
        let client = TVSimulatorLiveClient(makeClient("protected"))
        let lineup = try await client.channels()
        let guide = try await client.guide()
        XCTAssertEqual(lineup.uniqueChannels.map(\.id), ["one", "two"])
        XCTAssertEqual(guide.channels.first?.programs.first?.title, "Evening game")
        XCTAssertNil(client.protectedID)
        do {
            _ = try await client.tune(channelID: "one")
            XCTFail("Protected content cannot play in Simulator")
        } catch LiveTVError.server(let message, 426) {
            XCTAssertTrue(message.contains("physical Apple TV"))
        }
        XCTAssertEqual(client.protectedID, "one")
    }

    func testSimulatorDoesNotMisclassifyClearHLSOrExpiredSignIn() async throws {
        let clear = TVSimulatorLiveClient(makeClient("clear"))
        let session = try await clear.tune(channelID: "one")
        XCTAssertNil(clear.protectedID)
        XCTAssertNil(session.fairPlay)
        await clear.release(session)
        let expired = TVSimulatorLiveClient(makeClient("expired"))
        do {
            _ = try await expired.tune(channelID: "one")
            XCTFail("Expected authentication error")
        } catch LiveTVError.server(let message, 401) {
            XCTAssertEqual(message, "Sign in again")
        }
        XCTAssertNil(expired.protectedID)
    }

    func testSimulatorRejectsUnexpectedFairPlayLease() async throws {
        let client = TVSimulatorLiveClient(makeClient("fairplay"))
        do {
            _ = try await client.tune(channelID: "one")
            XCTFail("Simulator received protected channel")
        } catch LiveTVError.server(_, 426) {}
        XCTAssertEqual(client.protectedID, "one")
    }
    #endif
}

private final class TVLiveFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return XCTFail("Missing request URL") }
        XCTAssertEqual(url.host, "tv-fixture.invalid")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        let channel = ["id": "one", "name": "One", "group": "Spectrum"]
        var payload: [String: Any] = [:]
        var status = 200
        if url.path.hasSuffix("/live/tune") {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Velvet-Client"), "ios")
            let caps = request.value(forHTTPHeaderField: "X-Velvet-Playback-Capabilities")
            #if targetEnvironment(simulator)
            XCTAssertEqual(caps, "hls-clear")
            #else
            XCTAssertEqual(caps, "hls-clear,hls-fairplay")
            #endif
            switch url.pathComponents[1] {
            case "protected":
                status = 426
                payload = ["error": "Arbitrary capability error"]
            case "expired":
                status = 401
                payload = ["error": "Sign in again"]
            default:
                payload = ["sessionId": "lease", "channel": channel, "mimeType": "application/vnd.apple.mpegurl",
                           "playbackPath": "/live/streams/lease/index.m3u8", "canSeek": false, "canPause": false]
                if url.pathComponents[1] == "fairplay" {
                    payload["drm"] = ["scheme": "fairplay", "licensePath": "/live/drm/lease",
                                      "certificatePath": "/live/cert/lease", "contentIdMode": "spectrum-content-id"]
                }
            }
        } else if url.path.hasSuffix("/live/channels") {
            payload = ["enabled": true, "sourceName": "Fixture", "channels": [channel, ["id": "two", "name": "Two"]]]
        } else if url.path.hasSuffix("/live/guide") {
            let program = ["id": "p", "title": "Evening game", "startTime": "2026-12-12T20:00:00Z", "endTime": "2026-12-12T22:00:00Z"]
            payload = ["enabled": true, "sourceName": "Fixture", "channels": [["channelId": "one", "programs": [program]]]]
        } else {
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertTrue(url.path.hasSuffix("/live/sessions/lease"))
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

import Combine
import Foundation

struct TVIncomingHandoff: Equatable, Identifiable {
    let id: String
    let target: PlayTarget
    let title: String?
    let profileId: String
    let positionMs: Int64
    let stream: StreamOption
}

/// The TV advertises an awake, foreground session. Keep its lease alive through
/// startup, then withdraw until playback ends so another phone can't interrupt.
@MainActor
final class TVHandoffReceiverService: ObservableObject {
    @Published private(set) var incoming: TVIncomingHandoff?
    @Published private(set) var startedID: String?

    private let defaults: UserDefaults
    private let session: URLSession
    private let deviceId: String
    var displayName: String { "Apple TV · " + String(deviceId.suffix(4)) }
    private let pollInterval: Duration
    private var backend: TVHandoffClient?
    private var profileId = ""
    private var lease: ReceiverLease?
    private var heartbeat: Task<Void, Never>?
    private var poller: Task<Void, Never>?
    private var candidate: TVIncomingHandoff?
    private var deadline: ContinuousClock.Instant?
    private var firstPosition: Int64?
    private var ready = false

    init(defaults: UserDefaults = .standard, session: URLSession = .shared,
         pollInterval: Duration = .seconds(1)) {
        self.defaults = defaults
        self.session = session
        self.pollInterval = pollInterval
        let key = "handoff_receiver_device"
        let uuid = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
        deviceId = uuid.uuidString
        defaults.set(deviceId, forKey: key)
    }

    deinit {
        heartbeat?.cancel()
        poller?.cancel()
    }

    func update(active: Bool, settings: SettingsStore) {
        guard active, let profile = settings.activeProfileId, !profile.isEmpty,
              var client = CompanionApi(settings: settings, handoffSession: session).handoffClient(),
              let url = URLComponents(string: client.baseURL), url.host != nil,
              ["https", "http"].contains(url.scheme?.lowercased()),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            backend = nil
            withdraw()
            return
        }
        client.timeout = 4
        if backend?.baseURL != client.baseURL || backend?.token != client.token {
            withdraw()
        }
        backend = client
        profileId = profile
        advertise()
    }

    /// AVPlayer can declare itself playing during its initial seek. Wait for
    /// actual time progression near the sender's position before taking over.
    func report(id: String, positionMs: Int64, playing: Bool, seekPending: Bool) {
        guard let incoming, incoming.id == id, startedID == nil else { return }
        guard playing, !seekPending,
              (max(0, incoming.positionMs - 2_000)...(incoming.positionMs + 15_000)).contains(positionMs) else {
            firstPosition = nil
            ready = false
            return
        }
        if let firstPosition, positionMs >= firstPosition {
            ready = positionMs - firstPosition >= 100
        } else {
            firstPosition = positionMs
            ready = false
        }
    }

    func fail(id: String) { dismiss(id: id) }

    func dismiss(id: String) {
        guard incoming?.id == id else { return }
        if let lease, startedID == nil { reject(id: id, lease: lease) }
        clearCandidate()
        startedID = nil
        advertise()
    }

    private func clearCandidate() {
        candidate = nil
        deadline = nil
        firstPosition = nil
        ready = false
        if incoming != nil { incoming = nil }
    }

    private func advertise() {
        guard let backend, lease == nil, startedID == nil else { return }
        let current = ReceiverLease(client: backend, deviceId: deviceId)
        lease = current
        heartbeat = Task { [weak self] in
            while !Task.isCancelled, self?.lease?.sessionId == current.sessionId {
                guard let presence = self?.presence(current, available: true) else { return }
                let confirmed = (try? await current.publish(presence)) == true
                guard self?.lease?.sessionId == current.sessionId, !Task.isCancelled else { return }
                if confirmed, self?.poller == nil { self?.startPolling(current) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func presence(_ current: ReceiverLease, available: Bool) -> ReceiverLease.Presence {
        // The server orders updates across sessions, even if an old offline
        // request arrives after the next foreground heartbeat.
        let key = "handoff_receiver_sequence"
        let sequence = max(defaults.integer(forKey: key) + 1, Int(Date().timeIntervalSince1970 * 1_000))
        defaults.set(sequence, forKey: key)
        return .init(deviceId: deviceId, sessionId: current.sessionId,
                     name: displayName, profileId: profileId,
                     sequence: sequence, available: available)
    }

    private func withdraw() {
        heartbeat?.cancel()
        poller?.cancel()
        heartbeat = nil
        poller = nil
        guard let current = lease else { return }
        lease = nil
        let offline = presence(current, available: false)
        if startedID == nil { clearCandidate() }
        // Withdrawing the lease also expires any in-flight claim on the server.
        Task { _ = try? await current.publish(offline) }
    }

    private func startPolling(_ current: ReceiverLease) {
        let interval = pollInterval
        poller = Task { [weak self] in
            while !Task.isCancelled, self?.lease?.sessionId == current.sessionId {
                try? await self?.poll(current)
                let delay = self?.candidate == nil ? interval : min(interval, .milliseconds(500))
                try? await Task.sleep(for: delay)
            }
        }
    }

    private func poll(_ current: ReceiverLease) async throws {
        if candidate == nil {
            guard let payload = try await current.claim(), lease?.sessionId == current.sessionId else { return }
            guard let item = payload.resolve(client: current.client) else {
                reject(id: payload.id, lease: current)
                return
            }
            candidate = item
            // Use a monotonic deadline rather than assuming synchronized clocks.
            // The server also checks its authoritative 120s lease on every ack.
            deadline = .now.advanced(by: .seconds(115))
        }
        guard let item = candidate else { return }
        if let deadline, deadline <= .now {
            reject(id: item.id, lease: current)
            clearCandidate()
            return
        }
        // The claim is delivered once. Retain it across transient status errors.
        // A lost started response is safe to retry; the ack is idempotent.
        let status: TVHandoffStatus
        if ready {
            status = try await current.ack(id: item.id, started: true)
        } else {
            status = try await current.client.status(id: item.id)
        }
        guard lease?.sessionId == current.sessionId, candidate?.id == item.id else { return }
        switch status.state {
        case .claimed:
            if incoming == nil { incoming = item }
        case .started where incoming?.id == item.id:
            startedID = item.id
            withdraw()
        default:
            clearCandidate()
        }
    }

    private func reject(id: String, lease: ReceiverLease) {
        // A dropped failure mustn't keep the phone paused for the full startup
        // window. Retry the idempotent ack, then expire that foreground lease.
        Task { [weak self] in
            for _ in 0..<2 {
                guard self?.lease?.sessionId == lease.sessionId else { return }
                if (try? await lease.ack(id: id, started: false)) != nil { return }
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard self?.lease?.sessionId == lease.sessionId, self?.candidate == nil else { return }
            self?.withdraw()
            self?.advertise()
        }
    }
}

private struct ReceiverLease {
    let client: TVHandoffClient
    let deviceId: String
    let sessionId = UUID().uuidString

    struct Presence: Encodable {
        let deviceId, sessionId, name, profileId: String
        let sequence: Int
        let available: Bool
    }

    func publish(_ presence: Presence) async throws -> Bool {
        struct Response: Decodable { let protocolVersion: Int; let accepted: Bool }
        let result: Response = try await client.send(path: "/handoff/presence",
                                                     body: JSONEncoder().encode(presence))
        return result.protocolVersion == 2 && result.accepted
    }

    func claim() async throws -> Payload? {
        struct Response: Decodable { let protocolVersion: Int; let handoff: Payload? }
        let identity = ["deviceId": deviceId, "sessionId": sessionId]
        let result: Response = try await client.send(path: "/handoff/v2/claim",
                                                     body: JSONEncoder().encode(identity))
        guard result.protocolVersion == 2 else { throw TVHandoffError.unsupported }
        return result.handoff
    }

    func ack(id: String, started: Bool) async throws -> TVHandoffStatus {
        struct Response: Decodable { let protocolVersion: Int; let accepted: Bool; let status: TVHandoffStatus }
        let ack = ["id": id, "deviceId": deviceId, "sessionId": sessionId, "state": started ? "started" : "failed"]
        let result: Response = try await client.send(path: "/handoff/v2/ack", body: JSONEncoder().encode(ack))
        guard result.protocolVersion == 2, result.status.protocolVersion == 2, result.status.id == id,
              result.accepted || result.status.state != .started else { throw TVHandoffError.invalidResponse }
        return result.status
    }

    struct Payload: Decodable {
        struct Hint: Decodable {
            let streamId, title, sourceName: String
            let bingeGroup: String?
        }

        let id, profileId, type: String
        let title: String?
        let mediaId: Int
        let season, episode: Int?
        let positionMs: Int64
        let playbackPath: String?
        let sourceHint: Hint?

        func resolve(client: TVHandoffClient) -> TVIncomingHandoff? {
            guard UUID(uuidString: id) != nil, !profileId.isEmpty, (1...Int(Int32.max)).contains(mediaId),
                  (0...604_800_000).contains(positionMs),
                  let hint = sourceHint, let path = playbackPath, path == "/stream/" + hint.streamId,
                  let url = URL(string: client.baseURL + path),
                  TVHandoffSource.streamId(url: url, backendURL: client.baseURL, headers: [:]) == hint.streamId else {
                return nil
            }
            let mediaType: MediaType
            switch type {
            case "movie" where season == nil && episode == nil:
                mediaType = .movie
            case "series", "show":
                guard let season, (0...100_000).contains(season),
                      let episode, (1...100_000).contains(episode) else { return nil }
                mediaType = .show
            default:
                return nil
            }
            let stream = StreamOption(url: url, title: hint.title, quality: nil, sizeBytes: nil,
                                      sourceName: hint.sourceName, bingeGroup: hint.bingeGroup,
                                      headers: client.token.isEmpty ? [:] : ["Authorization": "Bearer \(client.token)"])
            let target = PlayTarget(mediaId: mediaId, type: mediaType, season: season, episode: episode)
            return TVIncomingHandoff(id: id, target: target, title: title, profileId: profileId,
                                     positionMs: positionMs, stream: stream)
        }
    }
}

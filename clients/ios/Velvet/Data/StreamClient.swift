import VelvetCore
import Foundation

enum StreamStartupSelection {
    static func canAdvance(established: Bool, attempts: Int, remaining: Int, maximum: Int = 4) -> Bool {
        velvet_allow_switch(established, Int32(clamping: attempts), Int32(clamping: maximum), remaining > 0)
    }
}

extension StreamOption {
    /// Keep the media score independent of the backend's changing readiness.
    func qualityRank(_ preferred: String = "") -> UInt32 {
        let label = quality ?? ""
        return velvet_rank(title, title.utf8.count, label, label.utf8.count,
                           preferred, preferred.utf8.count, 1)
    }
}

/// Stremio-protocol-compatible stream resolution — 1:1 port of the Android
/// StreamRepositoryImpl.kt (+ StremioDtos.kt, inlined below).
///
/// All enabled sources are queried in parallel; each source gets its own
/// try/catch and a 12s timeout, so a dead/unauthorized source (e.g.
/// usenet-streamer answering 401 without its token) contributes an empty list
/// and never blocks or breaks the others.
final class StreamClient: StreamRepository {

    private static let sourceTimeoutNs: UInt64 = 12_000_000_000 // 12s
    private static let probeTimeoutNs: UInt64 = 6_000_000_000   // 6s (spec §3a)
    /// 128 KB − 1: `Range: bytes=0-131071` asks for exactly 131072 bytes.
    private static let probeRangeEnd = 131_071

    private let settings: SettingsStore
    private let session: URLSession
    private let startupSession: URLSession?
    /// Separate session for health probes: shorter timeouts, no caching (a cached
    /// 206 would make a dead NZB look alive) and ephemeral so 128 KB of video never
    /// lands in the shared URL cache.
    private let probeSession: URLSession

    init(settings: SettingsStore, startupSession: URLSession? = nil) {
        self.settings = settings
        self.startupSession = startupSession
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 12
        self.session = URLSession(configuration: config)

        let probeConfig = URLSessionConfiguration.ephemeral
        probeConfig.timeoutIntervalForRequest = 6
        probeConfig.timeoutIntervalForResource = 6
        probeConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        probeConfig.httpMaximumConnectionsPerHost = 8 // all candidates probe at once
        self.probeSession = URLSession(configuration: probeConfig)
    }

    // MARK: - StreamRepository

    func streams(imdbId: String, type: MediaType, season: Int?, episode: Int?) async -> [StreamOption] {
        if imdbId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let (sources, backend) = await MainActor.run { (settings.streamSources.filter(\.enabled), settings.syncUrl) }
        if sources.isEmpty { return [] }

        let streamPath: String
        switch type {
        case .movie:
            streamPath = "stream/movie/\(imdbId).json"
        case .show:
            guard let s = season, let e = episode else { return [] }
            streamPath = "stream/series/\(imdbId):\(s):\(e).json"
        }

        // Parallel per-source fetches; results re-assembled in source order so
        // ties in the (stable) sort behave exactly like the Android awaitAll.
        return await withTaskGroup(of: (Int, [StreamOption]).self) { group in
            for (index, source) in sources.enumerated() {
                group.addTask {
                    let options = await self.querySourceWithTimeout(source, streamPath, backend: backend)
                    return (index, options)
                }
            }
            var buckets = [[StreamOption]](repeating: [], count: sources.count)
            for await (index, options) in group {
                buckets[index] = options
            }
            return buckets.flatMap { $0 }
        }
    }

    /// THE stream ordering — the byte-for-byte twin of the backend's
    /// release::cmp_streams, so autopick, the picker order, and the server's
    /// pre-warm all agree on which release is "best":
    /// 2D > 3D, preferred-quality match, resolution, REMUX, dynamic range
    /// (DoVi > HDR10+ > HDR10/HDR), audio (TrueHD Atmos > DTS-X > TrueHD >
    /// DTS-HD MA > …), then size — size is a TIEBREAKER, not a proxy for
    /// quality: a 90 GB WEB-DL re-encode must never outrank a 60 GB UHD remux
    /// with DV and lossless audio, which is exactly what sorting size-first did.
    func sortStreams(_ streams: [StreamOption], preferredQuality: String) -> [StreamOption] {
        let keys = streams.map { $0.qualityRank(preferredQuality) }
        return streams.indices.sorted { l, r in
            let left = streams[l].startupReadiness?.rank ?? 1, right = streams[r].startupReadiness?.rank ?? 1
            if left != right { return left < right }
            if keys[l] != keys[r] { return keys[l] < keys[r] }
            let a = streams[l].sizeBytes ?? -1, b = streams[r].sizeBytes ?? -1
            return a == b ? l < r : a > b
        }.map { streams[$0] }
    }

    func autoPick(_ streams: [StreamOption], preferredQuality: String, previousBingeGroup: String?) -> StreamOption? {
        pickRanked(sortStreams(streams, preferredQuality: preferredQuality), previousBingeGroup: previousBingeGroup)
    }

    /// Read one cached snapshot for the whole list; the backend discovers media
    /// concurrently without tying up the client or its playback connections.
    func refreshStartupReadiness(_ streams: [StreamOption], waitForReady: Bool) async -> [StreamOption] {
        await readiness(streams, budget: waitForReady ? 3.5 : 2, singlePass: false, preferBest: waitForReady)
    }

    func quickStartupReadiness(_ streams: [StreamOption]) async -> [StreamOption] {
        await readiness(streams, budget: 0.45, singlePass: true)
    }

    private func readiness(_ streams: [StreamOption], budget: TimeInterval, singlePass: Bool,
                           preferBest: Bool = false) async -> [StreamOption] {
        let (backend, token, preferred) = await MainActor.run { (settings.syncUrl, settings.syncToken, settings.preferredQuality) }
        var indices = streams.indices.filter { StreamLookahead.belongsToBackend(streams[$0].url, base: backend) }
        guard !indices.isEmpty else { return streams }
        var updated = streams
        for index in indices {
            // A timeout alone cannot clear the server's unavailable verdict.
            if !singlePass || updated[index].startupReadiness?.status != "unavailable" {
                updated[index].startupReadiness = nil
            }
        }
        // Poll the highest quality batch first, even if an add-on put it last.
        // The input order is preserved for callers, including explicit picks.
        let keys = preferBest ? updated.map { $0.qualityRank(preferred) } : []
        func better(_ a: Int, _ b: Int) -> Bool {
            if keys[a] != keys[b] { return keys[a] < keys[b] }
            return (streams[a].sizeBytes ?? -1) > (streams[b].sizeBytes ?? -1)
        }
        if preferBest { indices.sort(by: better) }
        let clock = ProcessInfo.processInfo
        let start = clock.systemUptime
        var deadline = start + budget
        var firstReady: TimeInterval?
        var finalPoll = false
        repeat {
            for offset in stride(from: 0, to: indices.count, by: 256) {
                let remaining = deadline - clock.systemUptime
                guard remaining > 0, !Task.isCancelled else { return updated }
                let batch = Array(indices[offset..<min(offset + 256, indices.count)])
                let snapshot = updated
                let result = await StreamLookahead.startupReadiness(batch.map { snapshot[$0] }, backend: backend,
                                                                  token: token, timeout: min(1, remaining), session: startupSession)
                if let values = result.values {
                    for index in batch {
                        if let sid = StreamLookahead.streamId(updated[index].url), let readiness = values[sid] {
                            updated[index].startupReadiness = readiness
                        }
                    }
                } else if result.legacy {
                    // Older backends: small cached-health requests only, with
                    // the same overall deadline and four requests in flight.
                    for part in stride(from: 0, to: batch.count, by: 4) {
                        let remaining = deadline - clock.systemUptime
                        guard remaining > 0, !Task.isCancelled else { return updated }
                        await withTaskGroup(of: (Int, SourceStartupReadiness?).self) { group in
                            for index in batch[part..<min(part + 4, batch.count)] {
                                group.addTask {
                                    (index, await StreamLookahead.health(snapshot[index], timeout: min(1, remaining))?.startup)
                                }
                            }
                            for await (index, readiness) in group {
                                if let readiness { updated[index].startupReadiness = readiness }
                            }
                        }
                    }
                    return updated
                } else { return updated }
                if preferBest && batch.contains(where: { updated[$0].startupReadiness?.status == "ready" }) { break }
            }
            if singlePass || finalPoll { break }
            let now = clock.systemUptime
            var delay: Int64 = 200
            if preferBest {
                // A fresh winner stays available even if a later snapshot times out.
                // Only unresolved releases that can strictly improve it remain.
                let winner = indices.first { updated[$0].startupReadiness?.status == "ready" }
                if winner != nil && firstReady == nil {
                    firstReady = now
                    deadline = min(deadline, now + 2)
                }
                indices = indices.filter { i in
                    (updated[i].startupReadiness?.rank ?? 1) == 1 && (winner.map { better(i, $0) } ?? true)
                }
                delay = velvet_startup_wait_ms(Int64((now - start) * 1000), Int64((now - (firstReady ?? now)) * 1000),
                                               Int32(clamping: indices.count), firstReady != nil)
            } else if updated.contains(where: { $0.startupReadiness?.status == "ready" }) { break }
            guard delay > 0, now < deadline else { break }
            if preferBest {
                // Save the last 50 ms for a final status reply near the cutoff.
                let room = max(0, Int64((deadline - now) * 1000) - 50)
                finalPoll = delay >= room
                delay = min(delay, room)
            }
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
        } while !Task.isCancelled && clock.systemUptime < deadline
        return updated
    }

    // MARK: - health probes (spec §3a)

    /// Probes the first `limit` streams IN PARALLEL and returns the healthy ones in
    /// the input's (already sorted) order. Never throws — a failed probe just drops
    /// that candidate. If every probe fails, the input list comes back unchanged:
    /// trying a maybe-dead source and failing loudly beats showing "no streams".
    func probeStreams(_ streams: [StreamOption], limit: Int = 5) async -> [StreamOption] {
        guard limit > 0, !streams.isEmpty else { return streams }
        let candidates = Array(streams.prefix(limit))
        let health = await withTaskGroup(of: (Int, Bool).self, returning: [Bool].self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask {
                    (index, await self.isHealthy(candidate))
                }
            }
            var flags = [Bool](repeating: false, count: candidates.count)
            for await (index, healthy) in group {
                flags[index] = healthy
            }
            return flags
        }
        let healthy = candidates.indices.filter { health[$0] }.map { candidates[$0] }
        return healthy.isEmpty ? streams : healthy
    }

    /// Races one probe against a 6s clock (same idiom as the per-source timeout):
    /// cancelAll() tears the socket down, and a cancelled probe reads as unhealthy.
    private func isHealthy(_ stream: StreamOption) async -> Bool {
        await withTaskGroup(of: Bool?.self) { group in
            group.addTask {
                await self.probe(stream)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: Self.probeTimeoutNs)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? false
        }
    }

    /// GET with the stream's own headers plus `Range: bytes=0-131071`, redirects
    /// followed (URLSession default). Healthy = 200/206 AND at least one byte of
    /// body — the body is read as an async byte stream so a server that ignores
    /// Range can't drag a whole 20 GB file down before we know the answer; the task
    /// is cancelled the moment the first byte lands.
    private func probe(_ stream: StreamOption) async -> Bool {
        var request = URLRequest(url: stream.url)
        request.httpMethod = "GET"
        for (name, value) in stream.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue("bytes=0-\(Self.probeRangeEnd)", forHTTPHeaderField: "Range")
        do {
            let (bytes, response) = try await probeSession.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200 || http.statusCode == 206 else { return false }
            var iterator = bytes.makeAsyncIterator()
            let firstByte = try await iterator.next()
            return firstByte != nil
        } catch {
            return false // 4xx/5xx handled above; timeout, reset, cancellation here
        }
    }

    // MARK: - per-source query

    /// Races the fetch against a 12s clock; timeout or any error = [] for that source.
    private func querySourceWithTimeout(_ source: StreamSourceConfig, _ streamPath: String, backend: String) async -> [StreamOption] {
        await withTaskGroup(of: [StreamOption]?.self) { group in
            group.addTask {
                await self.querySource(source, streamPath, backend: backend)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: Self.sourceTimeoutNs)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll() // cancels the slow fetch's socket (URLSession is cancellable)
            return first ?? []
        }
    }

    private func querySource(_ source: StreamSourceConfig, _ streamPath: String, backend: String) async -> [StreamOption] {
        guard let base = Self.normalizeBaseUrl(source.baseUrl),
              let url = URL(string: "\(base)/\(streamPath)") else { return [] }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return [] // non-200 — never throw
            }
            let parsed = try JSONDecoder().decode(StremioStreamsResponse.self, from: data)
            return (parsed.streams ?? []).compactMap { option(from: $0, sourceName: source.name, sourceBase: base, backend: backend) }
        } catch {
            return [] // network error, bad JSON, cancellation — never throw
        }
    }

    /// Accepts pasted ".../manifest.json" URLs and trailing slashes; rejects non-http.
    private static func normalizeBaseUrl(_ raw: String) -> String? {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/manifest.json") { base.removeLast("/manifest.json".count) }
        if base.hasSuffix("/") { base.removeLast() }
        guard base.hasPrefix("http://") || base.hasPrefix("https://") else { return nil }
        return base
    }

    /// Rebase only registered Velvet streams returned by the configured
    /// resolver. Never forward another add-on's media to the household backend.
    static func playbackURL(_ raw: URL, queried: String, backend: String) -> URL {
        guard let source = normalizeBaseUrl(queried), let target = normalizeBaseUrl(backend),
              source == target, var base = URLComponents(string: target),
              base.host != nil, base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil,
              let advertised = URLComponents(url: raw, resolvingAgainstBaseURL: false),
              ["http", "https"].contains(advertised.scheme?.lowercased() ?? ""),
              advertised.user == nil, advertised.password == nil,
              let host = advertised.host, velvet_local_origin(host, host.utf8.count) else { return raw }
        let prefix = base.percentEncodedPath
        var path = advertised.percentEncodedPath
        if !velvet_handoff(path, path.utf8.count), !prefix.isEmpty, path.hasPrefix(prefix + "/") {
            path.removeFirst(prefix.count)
        }
        guard velvet_handoff(path, path.utf8.count) else { return raw }
        base.percentEncodedPath = prefix + path
        base.percentEncodedQuery = advertised.percentEncodedQuery
        base.percentEncodedFragment = advertised.percentEncodedFragment
        return base.url ?? raw
    }

    // MARK: - mapping & parsing

    private func option(from dto: StremioStreamDto, sourceName: String, sourceBase: String, backend: String) -> StreamOption? {
        // Torrent entries carry infoHash without url — only direct http(s) URLs are playable.
        let trimmedUrl = dto.url?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmedUrl,
              trimmedUrl.hasPrefix("http://") || trimmedUrl.hasPrefix("https://"),
              let playableUrl = URL(string: trimmedUrl) else { return nil }
        let haystack = [dto.behaviorHints?.filename, dto.title, dto.description, dto.name]
            .compactMap { $0 }
            .joined(separator: "\n")
        let sizeBytes: Int64?
        if let videoSize = dto.behaviorHints?.videoSize, videoSize > 0 {
            sizeBytes = Self.clampToInt64(videoSize)
        } else {
            sizeBytes = Self.parseSizeBytes(haystack)
        }
        let displayTitle = nonBlank(dto.behaviorHints?.filename)
            ?? (dto.title ?? dto.description)
                .flatMap { text -> String? in
                    text.components(separatedBy: .newlines)
                        .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            ?? dto.name
                .flatMap { name -> String? in
                    let flattened = name.replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return flattened.isEmpty ? nil : flattened
                }
            ?? "Stream"
        return StreamOption(
            url: Self.playbackURL(playableUrl, queried: sourceBase, backend: backend),
            title: displayTitle,
            quality: Self.parseQuality(haystack),
            sizeBytes: sizeBytes,
            sourceName: sourceName,
            bingeGroup: nonBlank(dto.behaviorHints?.bingeGroup),
            headers: dto.behaviorHints?.proxyHeaders?.request ?? [:],
            startupReadiness: dto.behaviorHints?.velvetSourceReadiness
        )
    }

    // NSRegularExpression is immutable and documented thread-safe.
    private static let quality2160 = try! NSRegularExpression(
        pattern: #"\b(2160p|4k|uhd|ultra\s*hd)\b"#, options: [.caseInsensitive])
    private static let quality1080 = try! NSRegularExpression(
        pattern: #"\b(1080p|fhd|full\s*hd)\b"#, options: [.caseInsensitive])
    private static let quality720 = try! NSRegularExpression(
        pattern: #"\b720p\b"#, options: [.caseInsensitive])
    private static let quality480 = try! NSRegularExpression(
        pattern: #"\b480p\b"#, options: [.caseInsensitive])

    /// Matches "12.3 GB", "700MB", "1,4 gb", "4.18 GiB" — first match wins.
    /// KB-and-up only: a bare "B" unit would misparse bit-depth tokens in release
    /// names ("HEVC.10b-GROUP" → 10 bytes) and silently corrupt stream sorting.
    private static let sizeText = try! NSRegularExpression(
        pattern: #"(\d+(?:[.,]\d+)?)\s*([TGMK]i?B)\b"#, options: [.caseInsensitive])

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func parseQuality(_ text: String) -> String? {
        if matches(quality2160, text) { return "2160p" }
        if matches(quality1080, text) { return "1080p" }
        if matches(quality720, text) { return "720p" }
        if matches(quality480, text) { return "480p" }
        return nil
    }

    private static func parseSizeBytes(_ text: String) -> Int64? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = sizeText.firstMatch(in: text, range: range),
              let valueRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text) else { return nil }
        let valueText = text[valueRange].replacingOccurrences(of: ",", with: ".")
        guard let value = Double(valueText) else { return nil }
        // Release tooling means binary sizes whether it writes "GB" or "GiB" — 1024-based.
        let multiplier: Double
        switch text[unitRange].uppercased() {
        case "TB", "TIB": multiplier = 1_099_511_627_776
        case "GB", "GIB": multiplier = 1_073_741_824
        case "MB", "MIB": multiplier = 1_048_576
        case "KB", "KIB": multiplier = 1_024
        default: return nil
        }
        let bytes = clampToInt64(value * multiplier)
        return (bytes ?? 0) > 0 ? bytes : nil
    }

    private static func clampToInt64(_ value: Double) -> Int64? {
        guard value.isFinite else { return nil }
        if value >= 9.2e18 { return Int64.max }
        if value <= -9.2e18 { return Int64.min }
        return Int64(value)
    }

    private func nonBlank(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }
}

// MARK: - Stremio wire DTOs

/// Stremio stream-addon protocol wire shapes (port of the Android StremioDtos.kt,
/// verified against a live addon with curl):
/// GET {base}/stream/movie/{imdbId}.json → {"streams":[...]}
/// Notes from real responses:
///  - "name"/"title" frequently contain newlines and emoji-decorated metadata ("💾 6.91 GB").
///  - Torrent-only entries carry "infoHash" instead of "url" — those are not playable here.
///  - behaviorHints.videoSize is a JSON number (bytes); declared Double so integer values parse too.
struct StremioStreamsResponse: Decodable {
    let streams: [StremioStreamDto]?
}

struct StremioStreamDto: Decodable {
    let url: String?
    let name: String?
    let title: String?
    let description: String?
    let behaviorHints: StremioBehaviorHintsDto?
}

struct StremioBehaviorHintsDto: Decodable {
    let bingeGroup: String?
    let filename: String?
    let videoSize: Double?
    let proxyHeaders: StremioProxyHeadersDto?
    let velvetSourceReadiness: SourceStartupReadiness?
}

struct StremioProxyHeadersDto: Decodable {
    let request: [String: String]?
}

import Foundation

private extension MediaItem {
    var mixKey: String { "\(type.rawValue):\(id)" }
    var mixYear: Int? { year.flatMap { Int($0.prefix(4)) } }
}

private let seasonalMixTitles = [
    "holiday_christmas": "Holiday lights",
    "holiday_halloween": "Midnight movies",
    "holiday_thanksgiving": "Home for the holidays",
    "holiday_newyear": "After midnight",
    "holiday_valentines": "Love stories",
]

/// Uses the profile's local cards and enabled rows without fetching individual title details.
func orbitMixes(
    rows: [(String, [MediaItem])],
    saved: [MediaItem],
    watching: [MediaItem]
) -> [(id: String, title: String, items: [MediaItem])] {
    var seen = Set<String>()
    let seeds = (watching.prefix(8) + saved.prefix(8)).filter { seen.insert($0.mixKey).inserted }
    let years = seeds.compactMap(\.mixYear)
    let formats = Dictionary(grouping: seeds, by: \.type).mapValues(\.count)
    let genres = Dictionary(grouping: seeds.flatMap(\.genres), by: { $0 }).mapValues(\.count)
    let catalog = rows.filter { $0.0 != "coming_soon" && $0.0 != "in_theaters" }

    // A saved card may carry only the year and format. Both still influence discovery.
    func affinity(_ item: MediaItem) -> Double {
        let genre = item.genres.compactMap { genres[$0] }.max() ?? 0
        let nearby = item.mixYear.map { year in years.filter { abs($0 - year) <= 4 }.count } ?? 0
        let format = formats[item.type, default: 0]
        return Double(min(genre, 3)) * 1.5 + Double(min(nearby, 4)) * 0.45 + Double(format) * 0.14
    }

    var candidates: [(item: MediaItem, score: Double)] = []
    for (id, items) in catalog {
        let priority: Double
        switch id {
        case "top10_today", "trending_shows", "popular_now": priority = 1
        case "new_to_stream", "acclaimed", "hidden_gems": priority = 0.5
        default: priority = 0
        }
        for (index, item) in items.enumerated() {
            let quality = (item.rating ?? 6) * 0.5 + (item.backdropUrl == nil ? 0 : 0.65)
            let score = affinity(item) + priority + quality - Double(index) * 0.11
            candidates.append((item, score))
        }
    }
    // Keep the best placement for duplicate titles. Stable ties follow catalog order.
    seen = Set((watching + saved).map(\.mixKey))
    candidates.sort { $0.score > $1.score }
    let ranked = candidates.compactMap { seen.insert($0.item.mixKey).inserted ? $0.item : nil }
    guard !ranked.isEmpty else { return [] }

    // Lead with a variety of genres and formats, filling any gaps in rank order.
    var counts = [String: Int]()
    var picks = [MediaItem]()
    var overflow = [MediaItem]()
    for item in ranked {
        let group = "\(item.type.rawValue):\(item.genres.first ?? "")"
        if counts[group, default: 0] < 2 {
            counts[group, default: 0] += 1
            picks.append(item)
            if picks.count == 14 { break }
        } else {
            overflow.append(item)
        }
    }
    picks.append(contentsOf: overflow.prefix(14 - picks.count))
    var result = [(id: "for_you", title: "For you", items: picks)]
    var featured = Set(picks.map(\.mixKey))

    func collect(_ id: String, _ title: String, matching: (MediaItem) -> Bool) {
        var items = [MediaItem]()
        for item in ranked where !featured.contains(item.mixKey) && matching(item) {
            items.append(item)
            if items.count == 16 { break }
        }
        guard items.count >= 4 else { return }
        result.append((id, title, items))
        featured.formUnion(items.map(\.mixKey))
    }

    for (id, items) in catalog {
        guard let title = seasonalMixTitles[id] else { continue }
        let seasonal = Set(items.map(\.mixKey))
        collect(id, title) { seasonal.contains($0.mixKey) }
    }
    collect("short_films", "Under 100 minutes") {
        $0.type == .movie && (1...99).contains($0.runtimeMinutes ?? 0)
    }
    collect("after_dark", "After dark") {
        $0.genres.contains { ["Horror", "Mystery", "Thriller"].contains($0) }
    }
    collect("other_worlds", "Other worlds") {
        $0.genres.contains { ["Sci-Fi", "Fantasy", "Sci-Fi & Fantasy"].contains($0) }
    }
    collect("comic_relief", "Comic relief") { $0.genres.contains("Comedy") }
    collect("rewind", "Y2K rewind") { (1998...2009).contains($0.mixYear ?? 0) }
    collect("high_stakes", "High stakes") {
        $0.genres.contains { ["Crime", "Action", "Action & Adventure"].contains($0) }
    }
    collect("true_stories", "True stories") { $0.genres.contains("Documentary") }
    return result
}

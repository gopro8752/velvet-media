import SwiftUI

struct OrbitEntry: Identifiable {
    let item: MediaItem
    var resume: ContinueWatchingEntry?
    var episode: HomeCategoryItem?
    var id: String { episode?.id ?? "\(item.type.rawValue):\(item.id)" }
    var image: URL? { episode?.stillUrl ?? item.backdropUrl ?? item.posterUrl }
    var caption: String { episode?.episodeTitle ?? item.title }
}

struct OrbitCollection: Identifiable {
    let id: String
    let title: String
    let entries: [OrbitEntry]
    var category: HomeCategory?
}

struct OrbitDeck: View {
    let collection: OrbitCollection
    let entry: OrbitEntry
    let listed: Bool
    let select: (OrbitEntry) -> Void
    let details: () -> Void
    let play: () -> Void
    let save: () -> Void
    let showTitles: () -> Void
    let showCollections: () -> Void
    let queue: (Bool) -> Void
    let remove: () -> Void

    @EnvironmentObject private var container: AppContainer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var enriched: MediaDetails?
    @State private var page: String?
    private var current: MediaDetails? {
        guard let enriched, enriched.item.type == entry.item.type, enriched.item.id == entry.item.id else { return nil }
        return enriched
    }

    var body: some View {
        GeometryReader { proxy in
            let small = proxy.size.height < 670
            let wide = proxy.size.width > 650
            let artHeight = proxy.size.height - (small ? 134 : 182)
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(collection.entries) { card in
                                Color.orbitInk
                                    .overlay {
                                        CardArtwork(url: card.image)
                                            .accessibilityHidden(true)
                                    }
                                    .frame(width: proxy.size.width, height: artHeight)
                                    .clipped()
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if entry.id == card.id { details() } else { select(card) }
                                    }
                                    .accessibilityLabel(card.item.title)
                                    .accessibilityAddTraits(.isButton)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $page)
                    .frame(height: artHeight)
                    .onChange(of: page) { _, id in
                        if let id, let card = collection.entries.first(where: { $0.id == id }), card.id != entry.id {
                            select(card)
                        }
                    }
                    .onChange(of: entry.id, initial: true) { old, id in
                        if page != id {
                            withAnimation(reduceMotion || old == id ? nil : .snappy(duration: 0.32)) { page = id }
                        }
                    }
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.56), location: 0),
                        .init(color: .clear, location: 0.28),
                        .init(color: .orbitInk.opacity(0.04), location: 0.40),
                        .init(color: .orbitInk.opacity(0.86), location: 0.79),
                        .init(color: .orbitInk, location: 1)
                    ], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: small ? 8 : 13) {
                        title(small: small, wide: wide)
                            .allowsHitTesting(false)
                        controls
                    }
                    .padding(.horizontal, wide ? 40 : 20)
                    .padding(.bottom, small ? 4 : 10)
                }
                collectionBar
                filmstrip(small: small)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .sensoryFeedback(.selection, trigger: entry.id)
        .task(id: entry.id) {
            do {
                try await Task.sleep(for: .milliseconds(140))
                let result = try await container.tmdb.details(id: entry.item.id, type: entry.item.type)
                try Task.checkCancellation()
                enriched = result
            } catch { /* Catalog art and title remain usable offline. */ }
        }
    }

    private func title(small: Bool, wide: Bool) -> some View {
        let item = current?.item ?? entry.item
        let subtitle = entry.episode?.episodeLabel ?? entry.resume?.label
        return VStack(alignment: .leading, spacing: small ? 6 : 10) {
            Group {
                if let logo = item.logoUrl {
                    AsyncImage(url: logo) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFit()
                        } else { titleText(item.title) }
                    }
                } else { titleText(item.title) }
            }
            .frame(maxWidth: wide ? 410 : 290, maxHeight: small ? 60 : 91, alignment: .bottomLeading)
            .shadow(color: .black.opacity(0.55), radius: 12)
            HStack(spacing: 10) {
                if let rating = item.rating, rating > 0 {
                    Label(String(format: "%.1f", rating), systemImage: "star.fill").foregroundStyle(VelvetColors.gold)
                }
                Text(item.year ?? "")
                Text(item.type == .movie ? "Movie" : "Series")
                if let genre = item.genres.first { Text(genre) }
            }
            .font(VelvetFont.body(13, .semibold)).lineLimit(1)
            if let subtitle {
                Text(subtitle).font(VelvetFont.display(17)).foregroundStyle(Color.orbitMint).lineLimit(2)
            } else if !small, let overview = item.overview {
                Text(overview).font(VelvetFont.body(14)).foregroundStyle(.white.opacity(0.82))
                    .lineLimit(2).frame(maxWidth: 510, alignment: .leading)
            }
            if let progress = entry.resume?.progressFraction {
                ProgressView(value: min(1, max(0, progress))).tint(.orbitMint).frame(maxWidth: 420)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func titleText(_ title: String) -> some View {
        Text(title).font(VelvetFont.display(38, .bold)).lineLimit(2).minimumScaleFactor(0.58)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            let upcoming = current?.digitallyAvailable == false
            Button(action: upcoming ? details : play) {
                Label(upcoming ? "Details" : entry.resume == nil ? "Play" : "Resume",
                      systemImage: upcoming ? "info.circle" : "play.fill")
                    .font(VelvetFont.display(17, .bold)).foregroundStyle(Color.orbitInk)
                    .frame(maxWidth: 230).frame(height: 50).background(Color.orbitMint, in: Capsule())
            }
            if !upcoming { roundButton("info", "Details", action: details) }
            roundButton(listed ? "checkmark" : "plus", listed ? "Remove from My List" : "Add to My List", action: save)
            if collection.category != nil {
                Menu {
                    Button("Play all", systemImage: "play.fill") { queue(false) }
                    Button("Shuffle", systemImage: "shuffle") { queue(true) }
                    Button("Delete category", systemImage: "trash", role: .destructive, action: remove)
                } label: { disc("ellipsis") }.accessibilityLabel("Category options")
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func roundButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { disc(symbol) }.accessibilityLabel(label)
    }

    private func disc(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
            .frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 0.8))
    }

    private var collectionBar: some View {
        HStack(spacing: 12) {
            Button(action: showCollections) {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill").foregroundStyle(Color.orbitMint)
                    Text(collection.title).font(VelvetFont.display(20, .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                }
                .frame(height: 50).contentShape(Rectangle())
            }
            Spacer(minLength: 0)
            Button(action: showTitles) {
                HStack(spacing: 8) {
                    Text("\((collection.entries.firstIndex { $0.id == entry.id } ?? 0) + 1) / \(collection.entries.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Image(systemName: "square.grid.2x2.fill")
                }.frame(height: 50).contentShape(Rectangle())
            }.accessibilityLabel("All titles in \(collection.title)")
        }
        .buttonStyle(.plain).padding(.horizontal, 20)
    }

    private func filmstrip(small: Bool) -> some View {
        let height: CGFloat = small ? 72 : 112
        let width = height * 0.71
        return ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(collection.entries) { card in
                        let active = card.id == entry.id
                        Button {
                            if active { details() } else { select(card) }
                        } label: {
                            Color.orbitInk.overlay {
                                CardArtwork(url: card.episode?.stillUrl ?? card.item.posterUrl ?? card.image)
                            }
                            .frame(width: width, height: height)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                                active ? Color.orbitMint : .white.opacity(0.15), lineWidth: active ? 2.5 : 0.6))
                            .opacity(active ? 1 : 0.76)
                            .scaleEffect(active || reduceMotion ? 1 : 0.94)
                        }
                        .accessibilityLabel(card.caption)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(card.id)
                    }
                }.padding(.horizontal, 18)
            }
            .buttonStyle(.plain).scrollIndicators(.hidden).frame(height: height + 6)
            .onChange(of: entry.id, initial: true) { old, id in
                withAnimation(reduceMotion || old == id ? nil : .snappy) { reader.scrollTo(id, anchor: .center) }
            }
        }
    }
}

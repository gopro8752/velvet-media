import SwiftUI

struct DetailsHeaderView: View {
    let details: MediaDetails
    let height: CGFloat
    let contentWidth: CGFloat
    let expanded: Bool
    let topInset: CGFloat

    private var genreLine: String {
        let kind = details.item.type == .movie ? "Movie" : "Series"
        return ([kind] + details.item.genres.prefix(2)).joined(separator: "   /   ").uppercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(genreLine)
                .font(VelvetFont.body(10, .bold))
                .tracking(1.85)
                .foregroundStyle(Color.orbitMint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            logo
            metadata
        }
        .shadow(color: .black.opacity(0.45), radius: 9, y: 3)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .frame(maxWidth: contentWidth, alignment: .leading)
        .frame(maxWidth: .infinity, minHeight: max(200, height - topInset), alignment: .bottomLeading)
        .background {
            Color.orbitInk
                .overlay {
                    CardArtwork(url: details.item.backdropUrl ?? details.item.posterUrl)
                }
                .clipped()
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.4), location: 0),
                            .init(color: .clear, location: 0.24),
                            .init(color: .orbitInk.opacity(0.14), location: 0.44),
                            .init(color: .orbitInk.opacity(0.77), location: 0.8),
                            .init(color: .orbitInk, location: 1)
                        ], startPoint: .top, endPoint: .bottom
                    )
                }
                .overlay {
                    if expanded {
                        LinearGradient(colors: [.orbitInk.opacity(0.72), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                    }
                }
                .padding(.top, -topInset)
        }
    }

    @ViewBuilder
    private var logo: some View {
        if let url = details.item.logoUrl {
            AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFit().transition(.opacity)
                        .accessibilityLabel(details.item.title)
                } else {
                    title
                }
            }
            .frame(maxWidth: expanded ? 355 : 270, alignment: .leading)
            .frame(height: expanded ? 96 : 76, alignment: .bottomLeading)
        } else {
            title
        }
    }

    private var title: some View {
        Text(details.item.title)
            .font(VelvetFont.display(expanded ? 44 : 35, .bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.65)
    }

    private var metadata: some View {
        HStack(spacing: 13) {
            if let rating = details.item.rating, rating > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill").font(.system(size: 11))
                    Text(String(format: "%.1f", rating))
                }
                .foregroundStyle(VelvetColors.gold)
            }
            if let year = details.item.year { Text(year) }
            if details.item.type == .show, let count = DetailsFormat.seasonCount(details.seasons) {
                Text(count)
            } else if let minutes = details.item.runtimeMinutes, minutes > 0 {
                Text(DetailsFormat.runtime(minutes))
            }
            if let cert = details.certification, !cert.isEmpty {
                Text(cert)
                    .font(VelvetFont.body(11, .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.42)))
            }
        }
        .font(VelvetFont.body(13, .medium))
        .foregroundStyle(.white.opacity(0.88))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

struct DetailsSynopsis: View {
    let text: String
    let tagline: String?
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var previewHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canExpand: Bool {
        fullHeight > previewHeight + 1 || tagline?.isEmpty == false
    }

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { expanded.toggle() }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    if expanded, let tagline, !tagline.isEmpty {
                        Text(tagline).italic().foregroundStyle(Color.orbitMint)
                    }
                    Text(text)
                        .lineLimit(expanded ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background { measure(limit: nil, height: $fullHeight) }
                        .background { measure(limit: 3, height: $previewHeight) }
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .frame(width: 25, height: 25)
                    .background(.white.opacity(0.08), in: Circle())
                    .opacity(canExpand ? 1 : 0)
            }
            .font(VelvetFont.body(14))
            .lineSpacing(3)
            .foregroundStyle(.white.opacity(0.78))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 730, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canExpand)
        .accessibilityHint(canExpand ? (expanded ? "Collapse description" : "Read full description") : "")
    }

    private func measure(limit: Int?, height: Binding<CGFloat>) -> some View {
        Text(text)
            .lineLimit(limit)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .background {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size.height, initial: true) { _, value in
                        height.wrappedValue = value
                    }
                }
            }
    }
}

struct DetailsSeasonPicker: View {
    let seasons: [Season]
    let selectedSeason: Int?
    let onSelect: (Int) -> Void
    let onMarkSeasonWatched: (Season) -> Void
    let onClearSeasonHistory: (Season) -> Void

    private func label(_ season: Season) -> String {
        let name = season.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Season \(season.number)" : name
    }

    var body: some View {
        if let current = seasons.first(where: { $0.number == selectedSeason }) ?? seasons.first {
            HStack(spacing: 10) {
                Menu {
                    Picker("Season", selection: Binding(get: { current.number }, set: onSelect)) {
                        ForEach(seasons, id: \.number) { season in
                            Text(label(season)).tag(season.number)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(label(current)).font(VelvetFont.display(20)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.orbitMint)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .tint(.white)
                Spacer(minLength: 2)
                if current.episodeCount > 0 {
                    Text(current.episodeCount == 1 ? "1 episode" : "\(current.episodeCount) episodes")
                        .font(VelvetFont.body(12)).foregroundStyle(.white.opacity(0.6))
                }
                Menu {
                    Button { onMarkSeasonWatched(current) } label: {
                        Label("Mark season watched", systemImage: "text.badge.checkmark")
                    }
                    Button(role: .destructive) { onClearSeasonHistory(current) } label: {
                        Label("Clear season history", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Season options")
                .tint(.white)
            }
            .padding(.leading, 20)
            .padding(.trailing, 10)
        }
    }
}

// MARK: - episode row

struct DetailsEpisodeRow: View {
    let episode: Episode
    let watched: Bool
    /// Only the in-progress episode carries a fraction.
    let progressFraction: Double?

    private static let stillWidth: CGFloat = 128
    private static let stillHeight: CGFloat = 72   // 16:9

    private var metaLine: String? {
        var parts: [String] = []
        if let minutes = episode.runtimeMinutes, minutes > 0 {
            parts.append(DetailsFormat.runtime(minutes))
        }
        if let airDate = episode.airDate, !airDate.isEmpty {
            parts.append(DetailsFormat.airDate(airDate))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    var body: some View {
        HStack(spacing: 12) {
            still

            VStack(alignment: .leading, spacing: 3) {
                Text(episode.title)
                    .font(VelvetFont.display(16, .semibold))
                    .foregroundStyle(VelvetColors.textPrimary)
                    .lineLimit(2)
                if let metaLine {
                    Text(metaLine)
                        .font(VelvetFont.body(11))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview)
                        .font(VelvetFont.body(12))
                        .foregroundStyle(VelvetColors.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if watched {
                Image(systemName: "checkmark.circle.fill")
                    .font(VelvetFont.body(16))
                    .foregroundStyle(Color.orbitMint)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private var still: some View {
        ZStack(alignment: .bottomLeading) {
            CardArtwork(url: episode.stillUrl)
                .frame(width: Self.stillWidth, height: Self.stillHeight)
                .overlay(alignment: .topLeading) {
                    Text("E\(episode.number)")
                        .font(VelvetFont.body(10, .bold))
                        .foregroundStyle(.white)
                        .padding(.vertical, 3).padding(.horizontal, 7)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(6)
                }
            if let fraction = progressFraction, fraction > 0, fraction < 1 {
                ZStack(alignment: .leading) {
                    Rectangle().fill(VelvetColors.trackInactive)
                    Rectangle()
                        .fill(Color.orbitMint)
                        .frame(width: Self.stillWidth * fraction)
                }
                .frame(width: Self.stillWidth, height: 3)
            }
        }
        .frame(width: Self.stillWidth, height: Self.stillHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Pulsing placeholder row shown while a season's episodes load.
struct DetailsEpisodePlaceholder: View {
    @State private var pulsed = false

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12)
                .fill(VelvetColors.cardPlaceholder)
                .frame(width: 128, height: 72)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(VelvetColors.cardPlaceholder)
                    .frame(maxWidth: 140)
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: 4)
                    .fill(VelvetColors.cardPlaceholder)
                    .frame(maxWidth: 90)
                    .frame(height: 9)
                RoundedRectangle(cornerRadius: 4)
                    .fill(VelvetColors.cardPlaceholder)
                    .frame(maxWidth: .infinity)
                    .frame(height: 9)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .opacity(pulsed ? 1.0 : 0.45)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                pulsed = true
            }
        }
    }
}

// MARK: - cast

struct DetailsCastRow: View {
    let cast: [CastMember]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 130), spacing: 12, alignment: .top)],
                  spacing: 22) {
            ForEach(Array(cast.enumerated()), id: \.offset) { _, member in
                VStack(spacing: 4) {
                    if let url = member.profileUrl {
                        CardArtwork(url: url)
                            .frame(width: 76, height: 76)
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.15)))
                            .padding(.bottom, 5)
                    } else {
                        Text(String(member.name.prefix(1)))
                            .font(VelvetFont.display(26))
                            .foregroundStyle(Color.orbitMint)
                            .frame(width: 76, height: 76)
                            .background(Color.orbitMint.opacity(0.1), in: Circle())
                            .padding(.bottom, 5)
                    }
                    Text(member.name).font(VelvetFont.display(14, .medium)).foregroundStyle(.white)
                    if let role = member.role, !role.isEmpty {
                        Text(role).font(VelvetFont.body(12)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}

// MARK: - error state

struct DetailsErrorView: View {
    let message: String
    let onRetry: () -> Void
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("Something went wrong")
                .font(VelvetFont.display(22, .semibold))
                .foregroundStyle(VelvetColors.textPrimary)
            Text(message)
                .font(VelvetFont.body(13))
                .foregroundStyle(VelvetColors.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            HStack(spacing: 12) {
                Button("Try Again", action: onRetry)
                    .buttonStyle(DetailsActionButtonStyle(prominent: true))
                Button("Go Back", action: onBack)
                    .buttonStyle(DetailsActionButtonStyle())
            }
            .padding(.top, 12)
        }
        .frame(maxWidth: 600)
        .padding(.horizontal, 32)
    }
}

// MARK: - button style

struct DetailsActionButtonStyle: ButtonStyle {
    var prominent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VelvetFont.display(17, .semibold))
            .lineLimit(1)
            .foregroundStyle(prominent ? Color.orbitInk : Color.white)
            .padding(.horizontal, prominent ? 16 : 12)
            .frame(minWidth: 52, minHeight: 52)
            .background {
                if prominent {
                    Capsule().fill(Color.orbitMint.gradient)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
                }
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

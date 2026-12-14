import SwiftUI
import SwiftData

struct TVDetailsView: View {
    let item: MediaItem
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        TVDetailsContent(item: item, container: container,
                         profileID: settings.activeProfileId ?? ProfileStore.defaultId)
            .id("\(item.type.rawValue):\(item.id):\(settings.activeProfileId ?? ProfileStore.defaultId)")
    }
}

private struct TVDetailsContent: View {
    @StateObject private var vm: DetailsViewModel
    @Query private var progressRows: [WatchProgress]
    @Query private var watchedRows: [WatchedEpisode]
    @Query private var listRows: [MyListItem]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedDescription = false
    @State private var presentation: TVPlaybackPresentation?

    init(item: MediaItem, container: AppContainer, profileID: String) {
        _vm = StateObject(wrappedValue: DetailsViewModel(item: item, tmdb: container.tmdb,
            playback: container.playback, streams: container.streams, settings: container.settings))
        let mediaID = item.id
        let type = item.type.rawValue
        _progressRows = Query(filter: #Predicate<WatchProgress> {
            $0.mediaId == mediaID && $0.typeKey == type && $0.profileId == profileID
        })
        _watchedRows = Query(filter: #Predicate<WatchedEpisode> {
            $0.mediaId == mediaID && $0.profileId == profileID
        })
        _listRows = Query(filter: #Predicate<MyListItem> {
            $0.mediaId == mediaID && $0.typeKey == type && $0.profileId == profileID
        })
    }

    private var watched: Set<DetailsViewModel.EpisodeKey> {
        Set(watchedRows.map { DetailsViewModel.EpisodeKey(season: $0.season, episode: $0.episode) })
    }

    var body: some View {
        ZStack {
            VelvetColors.background.ignoresSafeArea()
            if let details = vm.details { loaded(details) }
            else if let error = vm.errorMessage {
                VStack(spacing: 30) {
                    TVEmptyState(symbol: "wifi.exclamationmark", title: "Couldn't load this title", message: error)
                        .frame(height: 320)
                    HStack(spacing: 25) {
                        Button("Try again") { Task { await vm.load() } }.buttonStyle(TVGlassButtonStyle(prominent: true))
                        Button("Back") { dismiss() }.buttonStyle(TVGlassButtonStyle())
                    }
                }
            } else { ProgressView().controlSize(.large).tint(VelvetColors.accent) }
        }
        .toolbar(.hidden, for: .tabBar)
        .task { await vm.loadIfNeeded() }
        .navigationDestination(for: MediaItem.self) { TVDetailsView(item: $0) }
        .fullScreenCover(item: $presentation) { TVPlayerSessionHost(target: $0.target, queue: $0.queue) }
    }

    private enum HeroControl: Hashable { case back, description, play, list, restart }
    @FocusState private var heroFocus: HeroControl?

    private func loaded(_ details: MediaDetails) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(details).id("details.hero")
                    if details.item.type == .show && !details.seasons.isEmpty { episodes(details) }
                    if !details.cast.isEmpty { cast(details.cast).padding(.top, 56) }
                    if !details.similar.isEmpty { similar(details.similar).padding(.top, 56) }
                }.padding(.bottom, 70)
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
            .defaultFocus($heroFocus, details.digitallyAvailable ? .play : .list)
            .onChange(of: heroFocus) { old, new in
                // The wide synopsis spans all three actions. Down should
                // return to Play even when My List is geometrically closer.
                if old == .description && (new == .list || new == .restart) && details.digitallyAvailable {
                    heroFocus = .play
                    return
                }
                guard old == nil, new != nil, !expandedDescription else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    scroll.scrollTo("details.hero", anchor: .top)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func header(_ details: MediaDetails) -> some View {
        let play = DetailsViewModel.resolvePlayState(details: details, progress: progressRows.first, watched: watched)
        return VStack(alignment: .leading, spacing: 0) {
            TVTitleArtwork(item: details.item, width: 864, height: 152)
            if let tagline = details.tagline, !tagline.isEmpty {
                Text(tagline).font(VelvetFont.body(28)).italic().lineLimit(1)
                    .foregroundStyle(VelvetColors.textSecondary).padding(.top, 16)
            }
            metadata(details).padding(.top, 20)
            if let description = details.item.overview, !description.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { expandedDescription.toggle() }
                } label: {
                    Text(description).font(VelvetFont.body(28)).lineSpacing(6)
                        .multilineTextAlignment(.leading).foregroundStyle(VelvetColors.textSecondary)
                        .lineLimit(expandedDescription ? nil : 5)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 1000, alignment: .leading)
                }
                .buttonStyle(TVDetailsButtonStyle(kind: .overview))
                .focused($heroFocus, equals: .description)
                .accessibilityLabel(description)
                .accessibilityHint(expandedDescription ? "Select to collapse description" : "Select to read full description")
                .accessibilityIdentifier("details.description")
                .accessibilityValue(expandedDescription ? "Expanded" : "Collapsed")
                .padding(.top, 20)
            }
            HStack(spacing: 24) {
                if details.digitallyAvailable {
                    Button { presentation = TVPlaybackPresentation(target: play.target) } label: {
                        Label(play.label, systemImage: "play.fill")
                    }.buttonStyle(TVShieldButtonStyle(kind: .standard))
                        .focused($heroFocus, equals: .play)
                        .accessibilityIdentifier("details.play")
                } else {
                    Label("Not available to stream yet", systemImage: "calendar")
                        .font(VelvetFont.body(24)).foregroundStyle(VelvetColors.textSecondary)
                }
                Button { vm.toggleMyList() } label: {
                    Label(listRows.isEmpty ? "My List" : "In List", systemImage: listRows.isEmpty ? "plus" : "checkmark")
                }.buttonStyle(TVShieldButtonStyle(kind: .standard)).focused($heroFocus, equals: .list)
                if play.showStartOver {
                    Button { presentation = TVPlaybackPresentation(target: vm.startOverTarget()) } label: {
                        Label("Start Over", systemImage: "arrow.clockwise")
                    }.buttonStyle(TVShieldButtonStyle(kind: .standard)).focused($heroFocus, equals: .restart)
                }
            }.padding(.top, 32)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, TVLayout.edge).padding(.top, 80).padding(.bottom, 36)
        .background { TVBackdrop(url: details.item.backdropUrl ?? details.item.posterUrl) }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 28, weight: .semibold))
                    .frame(width: 64, height: 64)
            }.buttonStyle(TVDetailsButtonStyle(kind: .back))
                .focused($heroFocus, equals: .back)
                .accessibilityLabel("Back").accessibilityIdentifier("details.back")
                .padding(.top, 64).padding(.trailing, TVLayout.edge)
        }
    }

    private func metadata(_ details: MediaDetails) -> some View {
        let item = details.item
        let length = item.type == .show ? DetailsFormat.seasonCount(details.seasons)
            : item.runtimeMinutes.flatMap { $0 > 0 ? DetailsFormat.runtime($0) : nil }
        let values = [details.certification, item.year, length,
                      item.rating.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil },
                      item.genres.prefix(3).joined(separator: ", ")]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return HStack(spacing: 16) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, text in
                if index != 0 { Text("·").foregroundStyle(VelvetColors.textTertiary) }
                if text == details.certification {
                    Text(text).font(VelvetFont.body(22, .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(VelvetColors.textSecondary))
                } else {
                    Text(text).foregroundStyle(text.hasPrefix("★") ? VelvetColors.gold : VelvetColors.textSecondary)
                }
            }
        }.font(VelvetFont.body(26, .medium)).foregroundStyle(VelvetColors.textSecondary).lineLimit(1)
    }

    private func episodes(_ details: MediaDetails) -> some View {
        let regular = details.seasons.filter { $0.number >= 1 }
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 20) {
                    ForEach(regular.isEmpty ? details.seasons : regular, id: \.number) { season in
                        Button { vm.selectSeason(season.number) } label: {
                            Text(season.name.isEmpty ? "Season \(season.number)" : season.name)
                                .font(VelvetFont.body(26, .semibold)).lineLimit(1)
                                .padding(.horizontal, 32).padding(.vertical, 16)
                        }
                        .buttonStyle(TVDetailsButtonStyle(kind: .season(vm.selectedSeason == season.number)))
                        .contextMenu {
                            Button("Mark season watched", systemImage: "checkmark") { vm.markSeasonWatched(season.number) }
                            Button("Clear season history", systemImage: "arrow.counterclockwise") { vm.clearSeasonHistory(season.number) }
                        }
                    }
                }.padding(.horizontal, TVLayout.edge).padding(.top, 28).padding(.bottom, 16)
            }.scrollIndicators(.hidden).scrollClipDisabled().focusSection()
            if vm.episodesLoading {
                ProgressView().frame(height: 230).frame(maxWidth: .infinity)
            } else if vm.episodes.isEmpty {
                Text("No episodes found for this season.")
                    .font(VelvetFont.body(26)).foregroundStyle(VelvetColors.textSecondary)
                    .padding(.horizontal, TVLayout.edge).padding(.vertical, 36)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(vm.episodes, id: \.number) { episode in episodeCard(episode) }
                }.padding(.horizontal, TVLayout.edge - 16)
            }
        }
    }

    private func episodeCard(_ episode: Episode) -> some View {
        let isWatched = episode.coveredEpisodes.allSatisfy {
            watched.contains(DetailsViewModel.EpisodeKey(season: $0.season, episode: $0.episode))
        }
        let metadata = [
            episode.runtimeMinutes.flatMap { $0 > 0 ? DetailsFormat.runtime($0) : nil },
            episode.airDate.flatMap { $0.isEmpty ? nil : DetailsFormat.airDate($0) }
        ].compactMap { $0 }.joined(separator: "  ·  ")
        return Button {
            presentation = TVPlaybackPresentation(target: PlayTarget(mediaId: vm.item.id, type: .show,
                                                                      season: episode.season, episode: episode.number))
        } label: {
            HStack(spacing: 32) {
                TVArtwork(url: episode.stillUrl ?? vm.details?.item.backdropUrl)
                    .frame(width: 336, height: 189)
                    .overlay(alignment: .bottomLeading) {
                        if let row = progressRows.first, row.durationMs > 0, row.positionMs > 0,
                           episode.covers(season: row.season ?? -1, episode: row.episode ?? -1) {
                            let fraction = min(1, Double(row.positionMs) / Double(row.durationMs))
                            Rectangle().fill(.white.opacity(0.25)).frame(height: 6)
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(VelvetColors.match).frame(width: 336 * fraction)
                                }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 4) {
                    Text("E\(episode.number) · \(episode.title)").font(VelvetFont.display(32, .semibold))
                        .foregroundStyle(VelvetColors.textPrimary).lineLimit(episode.parts.count > 1 ? 2 : 1)
                    if !metadata.isEmpty {
                        Text(metadata).font(VelvetFont.body(22)).foregroundStyle(VelvetColors.textTertiary)
                    }
                    if let description = episode.overview, !description.isEmpty {
                        Text(description).font(VelvetFont.body(24)).foregroundStyle(VelvetColors.textSecondary)
                            .lineLimit(2).padding(.top, 6)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                if isWatched {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 40))
                        .foregroundStyle(VelvetColors.match).accessibilityLabel("Watched")
                }
            }.padding(16).contentShape(Rectangle())
        }
        .buttonStyle(TVDetailsButtonStyle(kind: .episode))
        .contextMenu {
            Button(isWatched ? "Mark unwatched" : "Mark watched", systemImage: "checkmark") {
                if isWatched { vm.unmarkEpisodeWatched(episode) } else { vm.markEpisodeWatched(episode) }
            }
            Button("Mark all up to here watched", systemImage: "checkmark.circle") { vm.markWatchedUpTo(episode) }
            if let progress = progressRows.first,
               episode.covers(season: progress.season ?? -1, episode: progress.episode ?? -1) {
                Button("Clear resume position", systemImage: "arrow.counterclockwise") { vm.clearEpisodeProgress() }
            }
        }
    }

    private func cast(_ members: [CastMember]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TVSectionHeader(title: "Cast").padding(.horizontal, TVLayout.edge)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(members, id: \.self) { member in TVCastPortrait(member: member) }
                }.padding(.horizontal, TVLayout.edge).padding(.vertical, 12)
            }.scrollIndicators(.hidden).scrollClipDisabled()
        }.focusSection()
    }

    private func similar(_ items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TVSectionHeader(title: "More Like This").padding(.horizontal, TVLayout.edge)
            ScrollView(.horizontal) {
                HStack(spacing: TVLayout.railGap) {
                    ForEach(items, id: \.self) { item in
                        NavigationLink(value: item) { TVMediaCard(item: item, shield: true) }
                            .buttonStyle(TVShieldCardStyle())
                            .contextMenu {
                                Button(vm.isInMyList(item) ? "Remove from My List" : "Add to My List", systemImage: "plus") {
                                    vm.toggleMyList(for: item)
                                }
                            }
                    }
                }.padding(.horizontal, TVLayout.edge).padding(.vertical, 24)
            }.scrollIndicators(.hidden).scrollClipDisabled()
        }.focusSection()
    }
}

private struct TVDetailsButtonStyle: ButtonStyle {
    enum Kind { case back, overview, season(Bool), episode }
    let kind: Kind
    func makeBody(configuration: Configuration) -> some View {
        StyledControl(configuration: configuration, kind: kind)
    }

    private struct StyledControl: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        @ViewBuilder var body: some View {
            switch kind {
            case .overview:
                configuration.label
                    .background(focused ? VelvetColors.surfaceHighlight.opacity(0.65) : .clear,
                                in: RoundedRectangle(cornerRadius: 8))
            case .episode:
                configuration.label
                    .background(focused ? VelvetColors.surfaceElevated : .clear, in: RoundedRectangle(cornerRadius: 24))
                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(focused ? Color.white : .clear, lineWidth: 4))
            case .season(let selected):
                configuration.label
                    .foregroundStyle(selected ? VelvetColors.background : focused ? VelvetColors.textPrimary : VelvetColors.textSecondary)
                    .background(selected ? VelvetColors.accent : focused ? VelvetColors.surfaceHighlight : VelvetColors.surfaceElevated,
                                in: Capsule())
                    .overlay(Capsule().stroke(focused ? Color.white : .clear, lineWidth: 4))
                    .scaleEffect(focused ? 1.05 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
            case .back:
                configuration.label
                    .foregroundStyle(focused ? VelvetColors.background : VelvetColors.textPrimary)
                    .background(focused ? VelvetColors.textPrimary : .black.opacity(0.32), in: Circle())
            }
        }
    }
}

private struct TVCastPortrait: View {
    let member: CastMember
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 12) {
            TVArtwork(url: member.profileUrl, symbol: "person.fill")
                .frame(width: 128, height: 128).clipShape(Circle())
            Text(member.name).font(VelvetFont.body(24, .medium))
                .foregroundStyle(VelvetColors.textSecondary).lineLimit(2)
        }.frame(width: 152).multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 16)
            .background(focused ? VelvetColors.surfaceElevated : .clear, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(focused ? Color.white : .clear, lineWidth: 4))
            .focusable().focused($focused)
            .scaleEffect(focused ? 1.05 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focused)
            .accessibilityElement(children: .combine)
            .accessibilityLabel([member.name, member.role].compactMap { $0 }.joined(separator: ", "))
    }
}

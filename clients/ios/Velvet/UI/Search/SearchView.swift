import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        let profile = settings.activeProfileId ?? ProfileStore.defaultId
        OrbitSearch(profile: profile).id(profile)
    }
}

private struct OrbitSearch: View {
    let profile: String
    @EnvironmentObject private var container: AppContainer
    @StateObject private var vm = SearchViewModel()
    @FocusState private var typing: Bool
    @State private var opened = false
    @State private var playTarget: PlayTarget?
    @State private var details: MediaItem?
    @State private var recent: [String] = []
    @State private var popular: [MediaItem] = []
    @State private var loadingPopular = true
    @State private var filter: MediaType?

    private var recentKey: String { "orbit.search.history.\(profile)" }
    private var discovering: Bool { vm.trimmedQuery.count < 2 }
    private var matches: [MediaItem] {
        if discovering { return popular }
        if vm.resultsFor != vm.trimmedQuery { return [] }
        if let filter { return vm.results.filter { $0.type == filter } }
        return vm.results
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Search")
                        .font(VelvetFont.display(35, .bold))
                        .padding(.horizontal, 20)
                        .id("top")
                    if discovering {
                        if !recent.isEmpty { history }
                        if !popular.isEmpty {
                            Text("Trending today")
                                .font(VelvetFont.display(20))
                                .padding(.horizontal, 20)
                        }
                    } else if !vm.results.isEmpty {
                        filters
                    }
                    if !matches.isEmpty {
                        results
                    } else if discovering ? loadingPopular : vm.searching {
                        ProgressView().tint(.orbitMint).frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        empty
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 20)
                .frame(maxWidth: 1200, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: vm.resultsFor) { _, _ in reader.scrollTo("top", anchor: .top) }
            .onChange(of: filter) { _, _ in reader.scrollTo("top", anchor: .top) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { input }
        .background {
            Color.orbitInk.ignoresSafeArea()
            RadialGradient(colors: [Color.orbitMint.opacity(0.14), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 480)
                .ignoresSafeArea()
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $details) { DetailsView(item: $0) }
        .playerPresenter(item: $playTarget)
        .onAppear {
            vm.configure(tmdb: container.tmdb)
            recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
            if !opened {
                opened = true
                typing = true
            }
        }
        .onDisappear { typing = false }
        .task {
            guard popular.isEmpty else { return }
            let titles = await container.tmdb.rowItems(rowId: "top10_today", page: 1)
            guard !Task.isCancelled else { return }
            popular = titles
            loadingPopular = false
        }
        .onChange(of: vm.trimmedQuery) { _, query in
            if query.count < 2 { filter = nil }
        }
    }

    private var input: some View {
        HStack(spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.orbitMint)
                TextField("Movies and shows", text: $vm.query)
                    .font(VelvetFont.body(17))
                    .focused($typing)
                    .tint(.orbitMint)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit {
                        rememberQuery()
                        vm.commitSearch()
                        typing = false
                    }
                if !vm.query.isEmpty {
                    Button {
                        vm.query = ""
                        typing = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, vm.query.isEmpty ? 18 : 4)
            .frame(height: 54)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(typing ? Color.orbitMint.opacity(0.58) : .white.opacity(0.18)))
            .contentShape(Capsule())
            .onTapGesture { typing = true }
            if typing {
                Button { typing = false } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 19, weight: .medium))
                        .frame(width: 48, height: 48)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Dismiss keyboard")
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 680)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [.clear, .orbitInk, .orbitInk], startPoint: .top, endPoint: .bottom))
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent").font(VelvetFont.display(20))
                Spacer()
                Button("Clear") { saveHistory([]) }
                    .font(VelvetFont.body(14, .medium)).foregroundStyle(Color.orbitMint)
                    .accessibilityLabel("Clear recent searches")
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recent, id: \.self) { term in
                        Button {
                            vm.query = term
                            vm.commitSearch()
                            rememberQuery()
                            typing = false
                        } label: {
                            Label(term, systemImage: "clock.arrow.circlepath")
                                .font(VelvetFont.body(14, .medium)).lineLimit(1)
                                .padding(.horizontal, 15).frame(height: 44)
                                .background(.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                saveHistory(recent.filter { $0 != term })
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func rememberQuery() {
        let query = vm.trimmedQuery
        guard query.count >= 2 else { return }
        let others = recent.filter { $0.localizedCaseInsensitiveCompare(query) != .orderedSame }
        saveHistory([query] + Array(others.prefix(9)))
    }

    private func saveHistory(_ terms: [String]) {
        recent = terms
        UserDefaults.standard.set(terms, forKey: recentKey)
    }

    private var filters: some View {
        HStack(spacing: 2) {
            filterButton("All", nil)
            filterButton("Movies", .movie)
            filterButton("Shows", .show)
        }
        .padding(4)
        .background(.white.opacity(0.08), in: Capsule())
        .padding(.horizontal, 20)
    }

    private func filterButton(_ title: String, _ type: MediaType?) -> some View {
        Button { filter = type } label: {
            Text(title).font(VelvetFont.display(15))
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(filter == type ? Color.orbitInk : Color.white)
                .background(filter == type ? Color.orbitMint : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(filter == type ? .isSelected : [])
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Text(discovering ? "Find a movie or show" : "No matches for “\(vm.trimmedQuery)”")
                .font(VelvetFont.display(21)).multilineTextAlignment(.center)
            if discovering {
                Text("Enter at least two characters.").font(VelvetFont.body(15)).foregroundStyle(.secondary)
            } else if !vm.results.isEmpty {
                Button("Show all results") { filter = nil }.tint(.orbitMint)
            } else {
                Button("Try again") { vm.commitSearch() }.tint(.orbitMint)
            }
        }
        .padding(24).frame(maxWidth: .infinity)
    }

    @Environment(\.horizontalSizeClass) private var sizeClass

    @ViewBuilder private var results: some View {
        if sizeClass == .regular {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145, maximum: 200), spacing: 14, alignment: .top)],
                      spacing: 22) {
                ForEach(matches, id: \.self) { item in
                    Button { open(item) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                                .overlay { CardArtwork(url: item.posterUrl ?? item.backdropUrl) }
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            caption(item)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { contextActions(for: item) }
                }
            }
            .padding(.horizontal, 20)
        } else {
            LazyVStack(spacing: 14) {
                ForEach(matches, id: \.self) { item in
                    HStack(spacing: 6) {
                        Button { open(item) } label: {
                            HStack(spacing: 14) {
                                CardArtwork(url: item.backdropUrl ?? item.posterUrl)
                                    .frame(width: 116, height: 76)
                                    .clipShape(RoundedRectangle(cornerRadius: 13))
                                caption(item)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .contextMenu { contextActions(for: item) }
                        Button { play(item) } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color.orbitMint)
                                .frame(width: 39, height: 39)
                                .background(Color.orbitMint.opacity(0.11), in: Circle())
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Play \(item.title)")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func caption(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.title)
                .foregroundStyle(.white)
                .font(VelvetFont.display(17)).lineLimit(2)
            HStack(spacing: 7) {
                Text(item.type == .movie ? "Movie" : "Series")
                if let year = item.year { Text(year) }
                if let rating = item.rating, rating > 0 {
                    Text("★ " + String(format: "%.1f", rating)).foregroundStyle(VelvetColors.gold)
                }
            }
            .font(VelvetFont.body(12, .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func open(_ item: MediaItem) {
        rememberQuery()
        typing = false
        details = item
    }

    private func play(_ item: MediaItem) {
        rememberQuery()
        typing = false
        playTarget = PlayTarget(mediaId: item.id, type: item.type, season: nil, episode: nil)
    }

    @ViewBuilder
    private func contextActions(for item: MediaItem) -> some View {
        Button("Go to details", systemImage: "info.circle") { open(item) }
        Button("Play", systemImage: "play.fill") { play(item) }
        let saved = container.playback.isInMyList(mediaId: item.id, typeKey: item.type.rawValue)
        Button(saved ? "Remove from My List" : "Add to My List",
               systemImage: saved ? "minus.circle" : "plus.circle") {
            container.playback.toggleMyList(item)
        }
    }
}

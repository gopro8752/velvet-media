import SwiftUI
import SwiftData

/// Profile-scoped discovery, resume and playback.
struct HomeView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: HomeViewModel?

    /// The namespace whose rails are shown. The migrated "default" until a
    /// profile is selected. Drives the .id() below so the profile-scoped @Query
    /// rebuilds the instant the active profile changes.
    private var activeProfileId: String { settings.activeProfileId ?? ProfileStore.defaultId }

    var body: some View {
        ZStack {
            VelvetColors.background.ignoresSafeArea()
            if let viewModel {
                HomeContent(viewModel: viewModel, activeProfileId: activeProfileId)
                    // Rebuild the @Query (and its captured profile predicate) when
                    // the active profile changes — Continue Watching / My List then
                    // show only the new profile's rows.
                    .id(activeProfileId)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if viewModel == nil {
                viewModel = HomeViewModel(
                    tmdb: container.tmdb,
                    settings: container.settings,
                    playback: container.playback,
                    companion: container.companion
                )
            }
        }
        // Spec §2 (reader side): the user is about to LOOK at Continue Watching —
        // pull the cursor-based delta now and tighten the cadence to 20s while
        // Home is the visible surface. No cursor reset, no full reconcile.
        .onAppear {
            container.sync.setHomeVisible(true)
            container.sync.pullNow()
            viewModel?.onHomeAppear()
        }
        .onDisappear { container.sync.setHomeVisible(false) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                container.sync.setHomeVisible(true)
                container.sync.pullNow()
                viewModel?.onHomeAppear()
            } else {
                container.sync.setHomeVisible(false)
            }
        }
        .onChange(of: activeProfileId) { _, _ in
            // Different profiles have their own discovery filtering and categories.
            viewModel?.refreshHiddenKeys()
            viewModel?.reloadProfileCategories()
        }
    }
}

private struct HomeContent: View {
    @ObservedObject var viewModel: HomeViewModel
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var profiles: ProfileStore

    private let activeProfileId: String

    @Query private var progressRows: [WatchProgress]
    @Query private var myListRows: [MyListItem]

    init(viewModel: HomeViewModel, activeProfileId: String) {
        self.viewModel = viewModel
        self.activeProfileId = activeProfileId
        // Profile-scoped, freshest first — only the active profile's rows.
        _progressRows = Query(
            filter: #Predicate<WatchProgress> { $0.profileId == activeProfileId },
            sort: \WatchProgress.updatedAt, order: .reverse)
        _myListRows = Query(
            filter: #Predicate<MyListItem> { $0.profileId == activeProfileId },
            sort: \MyListItem.addedAt, order: .reverse)
    }

    @State private var playTarget: PlayTarget?
    @State private var detailsItem: MediaItem?
    @State private var selection = ""
    @State private var positions: [String: String] = [:]
    @State private var showCollections = false
    @State private var showTitles = false
    @State private var pendingRemoval: HomeCategory?
    @State private var categoryPrompt = ""
    @State private var showCategoryComposer = false
    @State private var playbackQueue: HomeCategory?
    @State private var queueLoading = false
    @State private var queueError: String?
    @State private var queueLoadTask: Task<Void, Never>?
    @EnvironmentObject private var container: AppContainer

    // MARK: Derived local rails

    private var continueWatching: [ContinueWatchingEntry] {
        progressRows.compactMap { ContinueWatchingEntry(progress: $0) }
    }

    private var myListItems: [MediaItem] {
        myListRows.compactMap { HomeViewModel.mediaItem(from: $0) }
    }

    /// Home has literally nothing to show: every TMDB row failed and the local
    /// rails are empty. Friendly retry state instead of a silent blank page.
    private var showUnavailable: Bool {
        viewModel.allRowsFailed && progressRows.isEmpty && myListRows.isEmpty
            && viewModel.generatedCategories.isEmpty
    }

    private var collections: [OrbitCollection] {
        let watching = continueWatching
        let saved = myListItems
        var rows = [OrbitCollection]()
        if !watching.isEmpty {
            rows.append(OrbitCollection(id: "resume", title: "Continue Watching",
                entries: watching.map { OrbitEntry(item: $0.item, resume: $0) }))
        }
        let catalog = viewModel.tmdbRows.compactMap { spec -> (RowSpec, [MediaItem])? in
            guard case .loaded(let items) = viewModel.rowStates[spec.id], !items.isEmpty else { return nil }
            return (spec, items)
        }
        let mixes = orbitMixes(rows: catalog.map { ($0.0.id, $0.1) }, saved: saved, watching: watching.map(\.item))
        let curated = mixes.map { mix in
            OrbitCollection(id: "mix:" + mix.id, title: mix.title, entries: mix.items.map { OrbitEntry(item: $0) })
        }
        rows.append(contentsOf: curated.prefix(1))
        if !saved.isEmpty {
            rows.append(OrbitCollection(id: "saved", title: "My List", entries: saved.map { OrbitEntry(item: $0) }))
        }
        for category in viewModel.generatedCategories where !category.items.isEmpty && viewModel.canPlayCategory(category) {
            rows.append(OrbitCollection(id: "custom:" + category.id, title: category.title,
                entries: category.items.map { OrbitEntry(item: $0.item, episode: $0) }, category: category))
        }
        rows.append(contentsOf: curated.dropFirst())
        for (spec, items) in catalog where !mixes.contains(where: { $0.id == spec.id }) {
            rows.append(OrbitCollection(id: spec.id, title: spec.title, entries: items.map { OrbitEntry(item: $0) }))
        }
        return rows
    }

    var body: some View {
        let rows = collections
        let active = rows.first { $0.id == selection } ?? rows.first
        ZStack(alignment: .top) {
            Color.orbitInk.ignoresSafeArea()
            if let active, let entry = active.entries.first(where: { $0.id == positions[active.id] }) ?? active.entries.first {
                OrbitDeck(collection: active, entry: entry,
                    listed: myListRows.contains { $0.mediaId == entry.item.id && $0.typeKey == entry.item.type.rawValue },
                    select: { card in
                        selection = active.id
                        positions[active.id] = card.id
                    },
                    details: { detailsItem = entry.item },
                    play: {
                        playbackQueue = nil
                        playTarget = entry.resume?.target ?? entry.episode.map(categoryTarget) ?? viewModel.playTarget(for: entry.item)
                    },
                    save: { viewModel.toggleMyList(entry.item) },
                    showTitles: { showTitles = true }, showCollections: { showCollections = true },
                    queue: { shuffle in
                        if let category = active.category { startCategory(category, shuffle: shuffle) }
                    }, remove: { pendingRemoval = active.category })
                    .id(active.id)
                    .ignoresSafeArea(edges: .top)
                    .sheet(isPresented: $showTitles) {
                        OrbitTitles(collection: active, current: entry.id) { card in
                            selection = active.id
                            positions[active.id] = card.id
                            showTitles = false
                        } actions: { card in
                            if let resume = card.resume {
                                continueWatchingMenu(for: resume)
                            } else if active.id == "saved" {
                                myListMenu(for: card.item)
                            } else if let episode = card.episode {
                                Button("Play", systemImage: "play.fill") { playTarget = categoryTarget(episode) }
                                goToDetailsButton(for: card.item)
                                myListToggleButton(for: card.item)
                            } else { standardMenu(for: card.item) }
                        }
                    }
            } else if showUnavailable {
                HomeUnavailableView { viewModel.retryFailedRows() }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 10) {
                Image(systemName: "circle.hexagongrid.circle.fill").foregroundStyle(Color.orbitMint).font(.title2)
                Text("ORBIT").font(VelvetFont.display(19, .bold)).tracking(4)
                Spacer()
                Button { showCollections = true } label: {
                    Image(systemName: "square.stack.3d.up").frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel("Collections")
                Button { settings.profilePickerRequested = true } label: {
                    ProfileAvatar(profile: profiles.activeProfile, diameter: 37).frame(width: 44, height: 44)
                }.accessibilityLabel("Switch profile")
            }.buttonStyle(.plain).padding(.horizontal, 19).padding(.top, 4)
        }
        .sheet(isPresented: $showCollections) {
            OrbitLibrary(rows: rows, current: active?.id, select: { id in
                selection = id
                showCollections = false
            }, create: {
                viewModel.categoryError = nil
                showCategoryComposer = true
            }, remove: { pendingRemoval = $0 }, refresh: { await viewModel.refresh() })
            .sheet(isPresented: $showCategoryComposer) { categoryComposer }
            .confirmationDialog("Delete this collection?", isPresented: removalPresented, presenting: pendingRemoval) { category in
                Button("Delete " + category.title, role: .destructive) { viewModel.removeCategory(category.id) }
            }
        }
        .confirmationDialog("Delete this collection?", isPresented: Binding(
            get: { !showCollections && pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }), presenting: pendingRemoval) { category in
            Button("Delete " + category.title, role: .destructive) { viewModel.removeCategory(category.id) }
        }
        .navigationDestination(for: MediaItem.self) { item in
            DetailsView(item: item)
        }
        .navigationDestination(item: $detailsItem) { item in
            DetailsView(item: item)
        }
        .overlay {
            if queueLoading {
                ZStack {
                    Color.black.opacity(0.65).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("Preparing your playlist…")
                            .font(VelvetFont.body(15, .semibold))
                        Button("Cancel") {
                            queueLoadTask?.cancel()
                            queueLoadTask = nil
                            queueLoading = false
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(28)
                    .background(VelvetColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .alert("Couldn't start this category", isPresented: Binding(
            get: { queueError != nil }, set: { if !$0 { queueError = nil } }
        )) { Button("OK") { queueError = nil } } message: { Text(queueError ?? "") }
        .playerPresenter(item: $playTarget, queue: $playbackQueue)
    }

    private var removalPresented: Binding<Bool> {
        Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
    }

    private func startCategory(_ category: HomeCategory, shuffle: Bool) {
        guard !queueLoading, viewModel.canPlayCategory(category) else { return }
        let profile = settings.activeProfileId
        queueLoading = true
        queueLoadTask = Task { @MainActor in
            defer {
                if !Task.isCancelled { queueLoading = false; queueLoadTask = nil }
            }
            do {
                let queue = try await container.companion.categoryQueue(category, shuffle: shuffle)
                guard !Task.isCancelled, settings.activeProfileId == profile,
                      let first = queue.items.first else { return }
                playbackQueue = queue
                playTarget = first.target
            } catch {
                if !Task.isCancelled { queueError = error.localizedDescription }
            }
        }
    }

    private func categoryTarget(_ entry: HomeCategoryItem) -> PlayTarget {
        entry.season == nil ? viewModel.playTarget(for: entry.item) : entry.target
    }

    private var categoryComposer: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("What are you in the mood for?")
                    .font(VelvetFont.display(23, .semibold))
                Text("Try “Cartoon Network shows,” “Disney holiday episodes,” or “Star Wars movies in story order.” Years are optional. Type or use your keyboard’s microphone.")
                    .font(VelvetFont.body(15))
                    .foregroundStyle(VelvetColors.textSecondary)
                TextField("Describe your category", text: $categoryPrompt, axis: .vertical)
                    .lineLimit(3...5)
                    .textFieldStyle(.plain)
                    .padding(14)
                    .background(VelvetColors.cardPlaceholder, in: RoundedRectangle(cornerRadius: 12))
                    .disabled(viewModel.isGeneratingCategory)
                if let error = viewModel.categoryError {
                    Text(error).font(VelvetFont.body(14)).foregroundStyle(.orange)
                }
                if viewModel.isGeneratingCategory {
                    HStack { ProgressView(); Text("Building your category…") }
                } else {
                    Button("Create category") { viewModel.createCategory(prompt: categoryPrompt) }
                        .buttonStyle(.borderedProminent)
                        .disabled(categoryPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || categoryPrompt.count > 500)
                }
                Spacer()
            }
            .padding(24)
            .background(VelvetColors.background)
            .navigationTitle("Make a category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showCategoryComposer = false } } }
            .onChange(of: viewModel.isGeneratingCategory) { wasGenerating, isGenerating in
                if wasGenerating && !isGenerating && viewModel.categoryError == nil {
                    if let category = viewModel.generatedCategories.first {
                        selection = "custom:" + category.id
                    }
                    showCollections = false
                    categoryPrompt = ""
                    showCategoryComposer = false
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Context menus — exact Android long-press action sets

    /// CW show: Resume / Start episode over / Go to show / Remove from Continue
    /// Watching / Clear watch progress / My List toggle. Movie variant drops Clear
    /// and says "Start over" / "Go to movie".
    @ViewBuilder
    private func continueWatchingMenu(for entry: ContinueWatchingEntry) -> some View {
        let item = entry.item
        let isShow = item.type == .show
        Button {
            playTarget = entry.target
        } label: {
            Label("Resume", systemImage: "play.fill")
        }
        Button {
            playTarget = viewModel.startOver(entry)
        } label: {
            Label(isShow ? "Start episode over" : "Start over",
                  systemImage: "arrow.counterclockwise")
        }
        Button {
            detailsItem = item
        } label: {
            Label(isShow ? "Go to show" : "Go to movie", systemImage: "info.circle")
        }
        Button(role: .destructive) {
            viewModel.removeFromContinueWatching(item)
        } label: {
            Label("Remove from Continue Watching", systemImage: "xmark.circle")
        }
        if isShow {
            Button(role: .destructive) {
                viewModel.clearAllProgress(item)
            } label: {
                Label("Clear watch progress", systemImage: "trash")
            }
        }
        myListToggleButton(for: item)
    }

    /// My List rail: Go to details / Play / Remove from My List (destructive).
    @ViewBuilder
    private func myListMenu(for item: MediaItem) -> some View {
        goToDetailsButton(for: item)
        playButton(for: item)
        Button(role: .destructive) {
            viewModel.removeFromMyList(item)
        } label: {
            Label("Remove from My List", systemImage: "trash")
        }
    }

    /// Ordinary row cards: Go to details / Play / My List toggle.
    @ViewBuilder
    private func standardMenu(for item: MediaItem) -> some View {
        goToDetailsButton(for: item)
        playButton(for: item)
        myListToggleButton(for: item)
    }

    private func goToDetailsButton(for item: MediaItem) -> some View {
        Button {
            detailsItem = item
        } label: {
            Label("Go to details", systemImage: "info.circle")
        }
    }

    /// Plain target: shows resolve to the next unwatched episode downstream.
    private func playButton(for item: MediaItem) -> some View {
        Button {
            playTarget = PlayTarget(mediaId: item.id, type: item.type, season: nil, episode: nil)
        } label: {
            Label("Play", systemImage: "play.fill")
        }
    }

    /// Membership is resolved when the menu opens, so the label is final — no flicker.
    @ViewBuilder
    private func myListToggleButton(for item: MediaItem) -> some View {
        if viewModel.isInMyList(item) {
            Button {
                viewModel.toggleMyList(item)
            } label: {
                Label("Remove from My List", systemImage: "minus")
            }
        } else {
            Button {
                viewModel.toggleMyList(item)
            } label: {
                Label("Add to My List", systemImage: "plus")
            }
        }
    }
}

/// Full-screen friendly failure state: every TMDB row failed and there is no
/// local data to fall back on (rule 3: never dead-end).
private struct HomeUnavailableView: View {
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("Can't reach TMDB right now")
                .font(VelvetFont.display(21, .semibold))
                .foregroundStyle(VelvetColors.textPrimary)
            Text("Check your connection, then try again.")
                .font(VelvetFont.body(14))
                .foregroundStyle(VelvetColors.textSecondary)
                .padding(.top, 8)
            Button(action: onRetry) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Retry")
                        .font(VelvetFont.display(15, .semibold))
                }
                .foregroundStyle(VelvetColors.textPrimary)
                .padding(.horizontal, 22)
                .padding(.vertical, 11)
                .background(Capsule().fill(VelvetColors.accentDeep))
            }
            .buttonStyle(.plain)
            .padding(.top, 22)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
    }
}

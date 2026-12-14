import SwiftUI
import SwiftData

struct TVHomeView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var vm: HomeViewModel?
    private var profileID: String { settings.activeProfileId ?? ProfileStore.defaultId }

    var body: some View {
        ZStack {
            VelvetColors.background.ignoresSafeArea()
            if let vm { TVHomeContent(vm: vm, profileID: profileID).id(profileID) }
            else { ProgressView().tint(VelvetColors.accent) }
        }
        .task(id: TVServiceConfiguration(settings)) {
            vm = HomeViewModel(tmdb: container.tmdb, settings: settings,
                               playback: container.playback, companion: container.companion)
        }
        .onAppear {
            container.sync.setHomeVisible(true)
            container.sync.pullNow()
            vm?.onHomeAppear()
        }
        .onDisappear { container.sync.setHomeVisible(false) }
        .onChange(of: scenePhase) { _, phase in
            container.sync.setHomeVisible(phase == .active)
            if phase == .active { container.sync.pullNow(); vm?.onHomeAppear() }
        }
        .onChange(of: profileID) { _, _ in vm?.refreshHiddenKeys(); vm?.reloadProfileCategories() }
    }
}

private struct TVHomeContent: View {
    @ObservedObject var vm: HomeViewModel
    @EnvironmentObject private var profiles: ProfileStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pastHero = false
    @State private var initialFocusPlaced = false
    @State private var pinnedHero: MediaItem?
    private var featured: MediaItem? { pinnedHero ?? vm.hero }
    private enum Control: Hashable {
        case play, details, list, create, profile
        case card(String?, MediaItem)
    }
    @FocusState private var focus: Control?
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var settings: SettingsStore
    @Query private var progressRows: [WatchProgress]
    @Query private var listRows: [MyListItem]
    @State private var presentation: TVPlaybackPresentation?
    @State private var detailsItem: MediaItem?
    @State private var showComposer = false
    @State private var deleteCategory: HomeCategory?
    @State private var queueTask: Task<Void, Never>?
    @State private var queueLoading = false
    @State private var queueError: String?

    init(vm: HomeViewModel, profileID: String) {
        self.vm = vm
        _progressRows = Query(filter: #Predicate<WatchProgress> { $0.profileId == profileID },
                              sort: \WatchProgress.updatedAt, order: .reverse)
        _listRows = Query(filter: #Predicate<MyListItem> { $0.profileId == profileID },
                          sort: \MyListItem.addedAt, order: .reverse)
    }
    private var continuing: [ContinueWatchingEntry] { progressRows.compactMap(ContinueWatchingEntry.init) }
    private var list: [MediaItem] { listRows.compactMap(HomeViewModel.mediaItem) }

    private var catalog: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 44) {
                if !vm.allRowsFailed || !continuing.isEmpty || !list.isEmpty || !vm.generatedCategories.isEmpty {
                    hero.id("home.hero")
                }
                if !continuing.isEmpty { continueRail }
                if !list.isEmpty { mediaRail("My List", items: list) }
                ForEach(vm.generatedCategories) { category in categoryRail(category) }
                ForEach(vm.tmdbRows) { row in
                    if case let .loaded(items) = vm.rowStates[row.id], !items.isEmpty {
                        mediaRail(row.title, items: items, style: row.style, rowID: row.id)
                    }
                }
                if vm.allRowsFailed {
                    VStack(spacing: 22) {
                        TVEmptyState(symbol: "wifi.exclamationmark", title: "The catalog couldn't load",
                                     message: "Check your backend connection in Settings, then try again.")
                        Button("Try again") { vm.retryFailedRows() }.buttonStyle(TVGlassButtonStyle())
                    }.frame(height: 330).padding(.horizontal, TVLayout.edge)
                }
            }
            .padding(.bottom, 110)
        }
        .coordinateSpace(name: "homeScroll")
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    var body: some View {
        ScrollViewReader { scroll in
            catalog.onChange(of: focus) { _, control in
                switch control {
                case .play, .details, .list:
                    // Returning to a partially visible Play button must also
                    // bring the title artwork all the way back into view.
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        scroll.scrollTo("home.hero", anchor: .top)
                    }
                case let .card(rowID, item):
                    guard let rowID, rowID == vm.tmdbRows.first?.id,
                          pinnedHero?.id != item.id || pinnedHero?.type != item.type else { return }
                    pinnedHero = item
                default: break
                }
            }
        }
        .background(alignment: .top) {
            TVBackdrop(url: featured?.backdropUrl ?? featured?.posterUrl)
                .frame(height: 778)
                .overlay { heroTextScrim }
                .id(featured?.backdropUrl ?? featured?.posterUrl)
                .transition(.opacity)
                .opacity(pastHero ? 0 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: pastHero)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: featured?.backdropUrl)
        }
        .overlay(alignment: .top) { topBar }
        .ignoresSafeArea()
        .task(id: pinnedHero.map { "\($0.type.rawValue):\($0.id)" }) {
            // Like Shield, only the first discovery rail overrides rotation.
            // Avoid requesting a fresh logo for every item in a fast swipe.
            guard var item = pinnedHero else { return }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled,
                  let details = try? await container.tmdb.details(id: item.id, type: item.type),
                  !Task.isCancelled else { return }
            item.logoUrl = details.item.logoUrl ?? item.logoUrl
            item.backdropUrl = item.backdropUrl ?? details.item.backdropUrl
            item.runtimeMinutes = details.item.runtimeMinutes ?? item.runtimeMinutes
            item.overview = details.item.overview ?? item.overview
            if !details.item.genres.isEmpty { item.genres = details.item.genres }
            pinnedHero = item
        }
        .navigationDestination(for: MediaItem.self) { TVDetailsView(item: $0) }
        .navigationDestination(item: $detailsItem) { TVDetailsView(item: $0) }
        .fullScreenCover(item: $presentation) { entry in
            TVPlayerSessionHost(target: entry.target, queue: entry.queue)
        }
        .sheet(isPresented: $showComposer) { TVCreateCategoryView(vm: vm) }
        .confirmationDialog("Delete this category?", isPresented: Binding(
            get: { deleteCategory != nil }, set: { if !$0 { deleteCategory = nil } }
        ), titleVisibility: .visible) {
            Button("Delete category", role: .destructive) {
                if let category = deleteCategory { vm.removeCategory(category.id) }
                deleteCategory = nil
            }
            Button("Cancel", role: .cancel) { deleteCategory = nil }
        } message: { Text("This removes the category from your profile.") }
        .alert("Couldn't start this category", isPresented: Binding(
            get: { queueError != nil }, set: { if !$0 { queueError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(queueError ?? "") }
        .overlay { if queueLoading { queueOverlay } }
        .onDisappear { queueTask?.cancel(); queueTask = nil; queueLoading = false }
    }

    // The synopsis can cross very bright artwork. Feather the contrast boost
    // around the copy without darkening the title or the right-hand subject.
    private var heroTextScrim: some View {
        let ink = VelvetColors.background
        return LinearGradient(stops: [
            .init(color: ink.opacity(0.18), location: 0),
            .init(color: ink.opacity(0.48), location: 0.32),
            .init(color: ink.opacity(0.66), location: 0.53),
            .init(color: .clear, location: 0.69)
        ], startPoint: .leading, endPoint: .trailing)
        .mask(LinearGradient(stops: [
            .init(color: .clear, location: 0.17),
            .init(color: .white, location: 0.38),
            .init(color: .white, location: 0.55),
            .init(color: .clear, location: 0.77)
        ], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            Spacer()
            Text("VELVET").font(VelvetFont.display(40, .semibold)).tracking(12)
                .foregroundStyle(VelvetColors.textPrimary)
                .padding(.trailing, 36)
            Button { showComposer = true } label: {
                Image(systemName: "plus").font(.system(size: 30, weight: .medium))
            }
            .buttonStyle(TVHomeIconStyle())
            .accessibilityLabel("Create category")
            .accessibilityIdentifier("home.createCategory")
            .focused($focus, equals: .create)
            .overlay(alignment: .bottom) {
                if focus == .create {
                    Text("Create category").font(VelvetFont.body(22, .medium))
                        .foregroundStyle(VelvetColors.textPrimary)
                        .fixedSize().offset(y: 48).accessibilityHidden(true)
                }
            }
            if let profile = profiles.activeProfile {
                Button { settings.profilePickerRequested = true } label: {
                    Text(profile.initial).font(VelvetFont.display(28, .semibold))
                        .foregroundStyle(VelvetColors.textPrimary)
                        .frame(width: 64, height: 64)
                        .background(Color(hex: profile.color.profileColorHex), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(TVHomeIconStyle(avatar: true))
                .accessibilityLabel("Switch profile, \(profile.name)")
                .accessibilityIdentifier("home.profile")
                .focused($focus, equals: .profile)
                .padding(.leading, 28)
            }
        }
        .padding(.horizontal, TVLayout.edge)
        .padding(.top, 48).padding(.bottom, 24)
        .background(VelvetColors.background.opacity(pastHero ? 0.93 : 0))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: pastHero)
        .focusSection()
        .onMoveCommand(perform: pastHero || featured == nil ? nil : moveTopBarFocus)
    }

    private func moveTopBarFocus(_ direction: MoveCommandDirection) {
        switch direction {
        case .down: focus = .play
        case .left where focus == .profile: focus = .create
        case .right where focus == .create && profiles.activeProfile != nil: focus = .profile
        default: break
        }
    }

    // Match the Shield's 40dp safe margin and fixed artwork slot. Only the
    // descriptive content crossfades, keeping Siri Remote focus on the actions.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let item = featured {
                heroSummary(item)
                    .id("\(item.type.rawValue):\(item.id)")
                    .transition(.opacity)
                HStack(spacing: 20) {
                    Button { presentation = TVPlaybackPresentation(target: vm.playTarget(for: item)) } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(TVShieldButtonStyle(kind: .prominent))
                    .accessibilityIdentifier("home.heroPlay")
                    .focused($focus, equals: .play)
                    NavigationLink(value: item) { Label("Details", systemImage: "info.circle") }
                        .buttonStyle(TVShieldButtonStyle(kind: .outline))
                        .accessibilityIdentifier("home.heroDetails")
                        .focused($focus, equals: .details)
                    Button { vm.toggleMyList(item) } label: {
                        Label(heroSaved(item) ? "In My List" : "My List", systemImage: heroSaved(item) ? "checkmark" : "plus")
                    }
                    .buttonStyle(TVShieldButtonStyle(kind: .outline))
                    .accessibilityIdentifier("home.heroList")
                    .focused($focus, equals: .list)
                }
                .padding(.top, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                .onAppear {
                    guard !initialFocusPlaced else { return }
                    initialFocusPlaced = true
                    focus = .play
                }
            } else {
                ProgressView().tint(VelvetColors.textSecondary)
                    .frame(height: 442, alignment: .center)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: featured?.id)
        .padding(.horizontal, TVLayout.edge)
        .padding(.top, 80)
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.frame(in: .named("homeScroll")).minY < -320
        } action: { pastHero = $0 }
    }

    private func heroSummary(_ item: MediaItem) -> some View {
        let rating = item.rating.flatMap { $0 > 0 ? $0 : nil }
        let runtime = item.runtimeMinutes.flatMap { $0 > 0 ? DetailsFormat.runtime($0) : nil }
        let parts = [item.year, runtime].compactMap { $0 } + item.genres.prefix(2)
        return VStack(alignment: .leading, spacing: 0) {
            TVTitleArtwork(item: item, width: 810, height: 176)
                .frame(height: 184, alignment: .bottom)
            HStack(spacing: 0) {
                if let rating {
                    Text("★ " + String(format: "%.1f", rating)).foregroundStyle(VelvetColors.gold)
                }
                if !parts.isEmpty {
                    Text((rating == nil ? "" : "  ·  ") + parts.joined(separator: "  ·  "))
                }
            }
            .font(VelvetFont.body(28, .medium)).foregroundStyle(VelvetColors.textPrimary.opacity(0.83))
            .shadow(color: VelvetColors.background.opacity(0.75), radius: 4, y: 2)
            .lineLimit(1).frame(height: 36).padding(.top, 18)
            Text(item.overview ?? "").font(VelvetFont.body(28))
                .foregroundStyle(VelvetColors.textPrimary.opacity(0.88)).lineSpacing(5)
                .shadow(color: VelvetColors.background.opacity(0.85), radius: 4, y: 2)
                .lineLimit(2).frame(height: 82, alignment: .topLeading)
                .padding(.top, 14)
        }
        .frame(maxWidth: 1018, alignment: .leading)
    }

    private func heroSaved(_ item: MediaItem) -> Bool {
        listRows.contains { $0.mediaId == item.id && $0.typeKey == item.type.rawValue }
    }

    private func rowHeading(_ title: String) -> some View {
        Text(title).font(VelvetFont.display(36, .medium))
            .foregroundStyle(VelvetColors.textPrimary).lineLimit(1)
            .frame(height: 48, alignment: .leading)
    }

    private var continueRail: some View {
        VStack(alignment: .leading, spacing: 20) {
            rowHeading("Continue Watching").padding(.horizontal, TVLayout.edge)
            ScrollView(.horizontal) {
                HStack(spacing: TVLayout.railGap) {
                    ForEach(continuing) { entry in
                        Button { presentation = TVPlaybackPresentation(target: entry.target) } label: {
                            TVMediaCard(item: entry.item, landscape: true, subtitle: entry.label, progress: entry.progressFraction, shield: true)
                        }
                        .buttonStyle(TVShieldCardStyle())
                        .contextMenu {
                            Button("Details", systemImage: "info.circle") { detailsItem = entry.item }
                            Button("Start over", systemImage: "arrow.counterclockwise") {
                                presentation = TVPlaybackPresentation(target: vm.startOver(entry))
                            }
                            Button("Remove from Continue Watching", systemImage: "xmark", role: .destructive) {
                                vm.removeFromContinueWatching(entry.item)
                            }
                        }
                    }
                }.padding(.horizontal, TVLayout.edge)
            }.scrollIndicators(.hidden).scrollClipDisabled()
        }.focusSection()
    }

    private func mediaRail(_ title: String, items: [MediaItem], style: RowStyle = .poster,
                           rowID: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            rowHeading(title).padding(.horizontal, TVLayout.edge)
            ScrollView(.horizontal) {
                HStack(spacing: style == .top10 ? 40 : TVLayout.railGap) {
                    ForEach(Array(items.enumerated()), id: \.element) { index, item in
                        NavigationLink(value: item) {
                            TVMediaCard(item: item, landscape: style == .landscape, shield: true,
                                        rank: style == .top10 ? (item.rankInRow ?? index + 1) : nil)
                        }
                            .buttonStyle(TVShieldCardStyle())
                            .focused($focus, equals: .card(rowID, item))
                            .accessibilityIdentifier("home.card.\(item.type.rawValue).\(item.id)")
                            .contextMenu {
                                Button("Play", systemImage: "play.fill") {
                                    presentation = TVPlaybackPresentation(target: vm.playTarget(for: item))
                                }
                                Button(vm.isInMyList(item) ? "Remove from My List" : "Add to My List", systemImage: "plus") {
                                    vm.toggleMyList(item)
                                }
                            }
                    }
                }.padding(.horizontal, TVLayout.edge)
            }.scrollIndicators(.hidden).scrollClipDisabled()
        }.focusSection()
    }

    private func categoryRail(_ category: HomeCategory) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 32) {
                rowHeading(category.title)
                Spacer()
                Button { start(category, shuffle: false) } label: { Text("Play all") }
                    .buttonStyle(TVShieldButtonStyle())
                Button { start(category, shuffle: true) } label: { Text("Shuffle") }
                    .buttonStyle(TVShieldButtonStyle())
                Button { deleteCategory = category } label: { Text("Delete") }
                    .buttonStyle(TVShieldButtonStyle()).accessibilityLabel("Delete \(category.title)")
            }.padding(.horizontal, TVLayout.edge).focusSection()
            ScrollView(.horizontal) {
                HStack(spacing: TVLayout.railGap) {
                    ForEach(category.items) { entry in
                        Button {
                            presentation = TVPlaybackPresentation(target: entry.season == nil ? vm.playTarget(for: entry.item) : entry.target)
                        } label: {
                            TVMediaCard(item: categoryArtwork(entry), landscape: true,
                                        subtitle: entry.episodeLabel, shield: true)
                        }.buttonStyle(TVShieldCardStyle())
                        .contextMenu {
                            Button("Details", systemImage: "info.circle") { detailsItem = entry.item }
                            Button(vm.isInMyList(entry.item) ? "Remove from My List" : "Add to My List", systemImage: "plus") {
                                vm.toggleMyList(entry.item)
                            }
                        }
                    }
                }.padding(.horizontal, TVLayout.edge)
            }.scrollIndicators(.hidden).scrollClipDisabled()
        }.focusSection()
    }

    private func categoryArtwork(_ entry: HomeCategoryItem) -> MediaItem {
        var item = entry.item
        item.backdropUrl = entry.stillUrl ?? entry.backdropUrl
        return item
    }

    private var queueOverlay: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 28) {
                ProgressView().controlSize(.large)
                Text("Preparing your playlist…").font(VelvetFont.display(32))
                Button("Cancel") { queueTask?.cancel(); queueTask = nil; queueLoading = false }
                    .buttonStyle(TVGlassButtonStyle())
            }.padding(60).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 36))
        }
    }

    private func start(_ category: HomeCategory, shuffle: Bool) {
        guard !queueLoading, vm.canPlayCategory(category) else { return }
        let profile = settings.activeProfileId
        queueLoading = true
        queueTask = Task { @MainActor in
            defer { if !Task.isCancelled { queueLoading = false; queueTask = nil } }
            do {
                let queue = try await container.companion.categoryQueue(category, shuffle: shuffle)
                guard !Task.isCancelled, settings.activeProfileId == profile else { return }
                guard let first = queue.items.first else { queueError = "No playable items were found in this category."; return }
                presentation = TVPlaybackPresentation(target: first.target, queue: queue)
            } catch {
                if !Task.isCancelled { queueError = error.localizedDescription }
            }
        }
    }
}

private struct TVHomeIconStyle: ButtonStyle {
    var avatar = false
    func makeBody(configuration: Configuration) -> some View {
        TVHomeIconBody(configuration: configuration, avatar: avatar)
    }
}

private struct TVHomeIconBody: View {
    let configuration: ButtonStyleConfiguration
    let avatar: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: avatar ? 18 : 36)
        configuration.label
            .frame(width: 72, height: 72)
            .foregroundStyle(focused ? VelvetColors.textPrimary : VelvetColors.textSecondary)
            .background(avatar ? Color.clear : (focused ? VelvetColors.surfaceHighlight : VelvetColors.surface.opacity(0.55)), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(focused ? 1 : 0), lineWidth: 4) }
            .shadow(color: .white.opacity(focused ? 0.3 : 0), radius: 24)
            .scaleEffect(configuration.isPressed ? 0.96 : (focused ? 1.1 : 1))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}

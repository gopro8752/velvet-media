import SwiftUI

/// Only a root page handles Menu. The navigation stack, sheets and players
/// retain normal Back behavior, including returning to the same search result.
struct TVNavigationShell: View {
    @Binding var tab: TVTab
    @State private var showingDock = false
    @StateObject private var search = SearchViewModel()

    var body: some View {
        NavigationStack {
            Group {
                switch tab {
                case .home: TVHomeView()
                case .search: TVSearchView(vm: search)
                case .live: TVLiveTVView()
                case .sports: TVSportsView()
                case .settings: TVSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onExitCommand { presentDock(true) }
        }
        .fullScreenCover(isPresented: $showingDock) {
            // A separate focus environment keeps the content mounted and
            // restores the exact previous item when the dock leaves.
            TVGlassDock(selected: tab) { destination in
                presentDock(false)
                tab = destination
            }
            .presentationBackground(.clear)
        }
        .onChange(of: tab) { _, _ in if showingDock { presentDock(false) } }
    }

    private func presentDock(_ visible: Bool) {
        // The glass shelf owns its transition. Avoid a second full-page slide.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { showingDock = visible }
    }
}

private struct TVGlassDock: View {
    let selected: TVTab
    let choose: (TVTab) -> Void
    @State private var shown = false
    @FocusState private var focus: TVTab?
    @Namespace private var scope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var closing = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(TVTab.allCases) { tab in
                Button { leave(to: tab) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.symbol).font(.system(size: 42, weight: .medium))
                            .frame(height: 52)
                        Text(tab.title).font(VelvetFont.body(20, .medium))
                    }
                    .frame(width: 152, height: 116)
                    .contentShape(Capsule())
                }
                .buttonStyle(TVDockItemStyle(active: tab == selected))
                .focused($focus, equals: tab)
                .prefersDefaultFocus(tab == selected, in: scope)
                .accessibilityIdentifier("dock." + tab.rawValue)
                .accessibilityAddTraits(tab == selected ? .isSelected : [])
            }
        }
        .focusScope(scope)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Capsule().fill(Color(red: 0.07, green: 0.07, blue: 0.1).opacity(0.46)))
        .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.48), .white.opacity(0.08), .white.opacity(0.24)], startPoint: .top, endPoint: .bottom), lineWidth: 2))
        .shadow(color: .black.opacity(0.36), radius: 24, y: 10)
        .opacity(shown ? 1 : 0)
        .offset(y: reduceMotion || shown ? 0 : 70)
        .padding(.bottom, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea()
        .task {
            focus = selected
            await Task.yield()
            withAnimation(motion) { shown = true }
        }
        .onExitCommand { leave() }
        .onMoveCommand { direction in
            // Horizontal focus is handled by the Siri Remote's focus
            // engine. Moving it again here would jump two items per tap.
            if direction == .up { leave() }
        }
    }

    private var motion: Animation {
        reduceMotion ? .linear(duration: 0.15) : .timingCurve(0.4, 0, 0.2, 1, duration: 0.42)
    }

    private func leave(to destination: TVTab? = nil) {
        guard !closing else { return }
        closing = true
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            shown = false
        } completion: {
            choose(destination ?? selected)
        }
    }
}

private struct TVDockItemStyle: ButtonStyle {
    let active: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let lilac = Color(red: 0.89, green: 0.85, blue: 1)
        configuration.label
            .foregroundStyle(focused ? lilac : active ? Color(red: 0.84, green: 0.77, blue: 1) : .white)
            .background(Capsule().fill(Color(red: 0.37, green: 0.32, blue: 0.49)
                .opacity(configuration.isPressed ? 0.57 : focused ? 0.43 : active ? 0.26 : 0)))
            .overlay(Capsule().strokeBorder(lilac.opacity(focused ? 1 : 0), lineWidth: 3))
            .shadow(color: lilac.opacity(focused ? 0.17 : 0), radius: 16)
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.96 : focused ? 1.02 : 1)
            .animation(.easeInOut(duration: 0.16), value: focused)
    }
}

private extension TVTab {
    var title: String {
        switch self {
        case .home: "Home"
        case .search: "Search"
        case .live: "Live TV"
        case .sports: "Live Sports"
        case .settings: "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .search: "magnifyingglass"
        case .live: "tv"
        case .sports: "sportscourt.fill"
        case .settings: "gearshape.fill"
        }
    }
}

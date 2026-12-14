import SwiftUI

struct TVProfilePickerView: View {
    var onSelect: (() -> Void)? = nil
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var settings: SettingsStore
    @State private var editor: ProfileEditor?
    @State private var deleting: Profile?
    @FocusState private var focus: Tile?
    @Namespace private var scope

    private enum Tile: Hashable {
        case profile(String), add
    }

    private struct ProfileEditor: Identifiable {
        let id = UUID()
        var profile: Profile?
    }

    // Shield uses a centered FlowRow in a 960 × 540 dp viewport. tvOS lays
    // out a 1920 × 1080 point canvas, including on Apple TV 4K.
    private static let tileWidth: CGFloat = 300
    private static let gap: CGFloat = 40

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 2 * TVLayout.edge
            let columns = max(1, Int((width + Self.gap) / (Self.tileWidth + Self.gap)))
            let tiles = profiles.profiles.map { Tile.profile($0.id) } + [.add]
            ScrollView {
                VStack(spacing: 56) {
                    Text("Who's watching?")
                        .font(VelvetFont.display(52, .semibold))
                        .foregroundStyle(VelvetColors.textPrimary)
                        .frame(height: 64)
                    VStack(spacing: Self.gap) {
                        ForEach(0..<((tiles.count + columns - 1) / columns), id: \.self) { row in
                            HStack(spacing: Self.gap) {
                                ForEach(tiles.dropFirst(row * columns).prefix(columns), id: \.self) { tile in
                                    tileButton(tile)
                                        .buttonStyle(ProfileButtonStyle())
                                        .focused($focus, equals: tile)
                                        .prefersDefaultFocus(tile == tiles.first, in: scope)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .focusSection()
                        }
                    }
                }
                .padding(.horizontal, TVLayout.edge)
                .padding(.vertical, 48)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
            .focusScope(scope)
        }
        .background(VelvetColors.background)
        .ignoresSafeArea()
        .onChange(of: profiles.profiles.map(\.id), initial: true) { previous, current in
            // Place initial focus once. A sync while browsing must not steal it.
            if previous.isEmpty || previous == current {
                focus = current.first.map(Tile.profile) ?? .add
            } else if case .profile(let id) = focus, !current.contains(id) {
                focus = current.first.map(Tile.profile) ?? .add
            }
        }
        .onExitCommand {
            guard settings.profilePickerRequested, settings.profileChosenThisLaunch else { return }
            settings.profilePickerRequested = false
            onSelect?()
        }
        .fullScreenCover(item: $editor) { entry in
            TVProfileEditorView(profile: entry.profile) { id in
                if entry.profile == nil {
                    profiles.select(id: id)
                    onSelect?()
                } else {
                    focus = .profile(id)
                }
            }
            .presentationBackground(.clear)
        }
        .confirmationDialog("Delete profile?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { profile in
            Button("Delete", role: .destructive) {
                profiles.delete(id: profile.id)
                focus = profiles.profiles.first.map { Tile.profile($0.id) } ?? .add
            }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("Delete \(profile.name)? Other profiles and their watch history will stay unchanged.")
        }
    }

    @ViewBuilder private func tileButton(_ tile: Tile) -> some View {
        switch tile {
        case .profile(let id):
            if let profile = profiles.profile(id: id) {
                Button {
                    profiles.select(id: id)
                    onSelect?()
                } label: {
                    ProfileTile(profile: profile, focused: focus == tile, active: settings.activeProfileId == id)
                        .frame(width: Self.tileWidth)
                }
                .accessibilityLabel(profile.name)
                .accessibilityIdentifier("profiles.\(profile.name)")
                .accessibilityHint("Hold Select to manage this profile")
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { editor = ProfileEditor(profile: profile) }
                    if profiles.canDelete(id: id) {
                        Button("Delete profile", systemImage: "trash", role: .destructive) { deleting = profile }
                    }
                }
            }
        case .add:
            Button { editor = ProfileEditor() } label: {
                ProfileTile(profile: nil, focused: focus == tile, active: false)
                    .frame(width: Self.tileWidth)
            }
            .accessibilityLabel("Add Profile")
            .accessibilityIdentifier("profiles.add")
        }
    }
}

private struct ProfileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
    }
}

private struct ProfileTile: View {
    let profile: Profile?
    let focused: Bool
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let side: CGFloat = 232
        let shape = RoundedRectangle(cornerRadius: side * 0.22, style: .circular)
        let secondary = focused ? VelvetColors.textPrimary : VelvetColors.textSecondary
        VStack(spacing: 20) {
            ZStack {
                if let profile {
                    shape.fill(Color(hex: profile.color.profileColorHex))
                    Text(profile.initial)
                        .font(VelvetFont.display(side * 0.44, .semibold))
                        .foregroundStyle(VelvetColors.textPrimary)
                } else {
                    shape.fill(focused ? VelvetColors.surfaceHighlight : VelvetColors.surface)
                    Image(systemName: "plus")
                        .font(.system(size: 54, weight: .medium))
                        .foregroundStyle(secondary)
                }
            }
            .frame(width: side, height: side)
            .overlay(shape.stroke(focused ? Color.white : Color.clear, lineWidth: 5))
            .shadow(color: .white.opacity(focused ? 0.35 : 0), radius: 32)
            .scaleEffect(focused ? 1.08 : 1)
            Text(profile?.name ?? "Add Profile")
                .font(VelvetFont.body(28, .medium))
                .foregroundStyle(active && !focused ? VelvetColors.accent : secondary)
                .lineLimit(1)
                .frame(height: 40)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focused)
    }
}

private struct TVProfileEditorView: View {
    let profile: Profile?
    let onSave: (String) -> Void
    @EnvironmentObject private var profiles: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?
    @Namespace private var scope

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(profile == nil ? "Add Profile" : "Rename Profile")
                    .font(VelvetFont.display(36, .medium))
                    .foregroundStyle(VelvetColors.textPrimary)
                    .padding(.bottom, 32)
                TextField(profile == nil ? "Name (e.g. Sarah)" : "Name", text: $name)
                    .font(VelvetFont.body(28))
                    .prefersDefaultFocus(true, in: scope)
                    .accessibilityIdentifier("profiles.name")
                    .onChange(of: name) { _, _ in error = nil }
                if let error {
                    Text(error).foregroundStyle(VelvetColors.danger)
                        .font(VelvetFont.body(24)).padding(.top, 16)
                } else if profile == nil {
                    Text("A color is assigned automatically. You can rename it any time.")
                        .foregroundStyle(VelvetColors.textSecondary)
                        .font(VelvetFont.body(24, .medium)).padding(.top, 16)
                }
                HStack(spacing: 24) {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(TVGlassButtonStyle())
                    Button("Save") { save() }.buttonStyle(TVGlassButtonStyle())
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("profiles.save")
                }.padding(.top, 40)
            }
            .padding(48)
            .frame(width: 880)
            .background(VelvetColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 28))
            .focusScope(scope)
        }
        .onAppear { name = profile?.name ?? "" }
        .onExitCommand { dismiss() }
    }

    private func save() {
        if let profile {
            guard profiles.rename(id: profile.id, to: name) else { error = "That name is already in use."; return }
            onSave(profile.id)
        } else {
            guard let id = profiles.create(name: name) else { error = "That name is already in use."; return }
            onSave(id)
        }
        dismiss()
    }
}

import SwiftUI

struct OrbitLibrary: View {
    let rows: [OrbitCollection]
    let current: String?
    let select: (String) -> Void
    let create: () -> Void
    let remove: (HomeCategory) -> Void
    let refresh: () async -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 280), spacing: 12)], spacing: 12) {
                    ForEach(rows) { row in
                        Button { select(row.id) } label: {
                            Color.orbitInk
                                .aspectRatio(1.28, contentMode: .fit)
                                .overlay { CardArtwork(url: row.entries.first?.image) }
                                .overlay(LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.88)],
                                                        startPoint: .top, endPoint: .bottom))
                                .overlay(alignment: .bottomLeading) {
                                    Text(row.title).font(VelvetFont.display(18)).lineLimit(2)
                                        .multilineTextAlignment(.leading).padding(13)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 19))
                                .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(
                                    row.id == current ? Color.orbitMint : .white.opacity(0.14),
                                    lineWidth: row.id == current ? 2 : 0.8))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let category = row.category {
                                Button("Delete category", systemImage: "trash", role: .destructive) { remove(category) }
                            }
                        }
                    }
                }.padding(16)
            }
            .refreshable { await refresh() }
            .background(Color.orbitInk)
            .navigationTitle("Collections")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: create) {
                    Label("Create collection", systemImage: "sparkles")
                        .font(VelvetFont.display(17)).padding(.horizontal, 24).frame(height: 50)
                        .background(Color.orbitMint, in: Capsule()).foregroundStyle(Color.orbitInk)
                        .shadow(color: .black.opacity(0.55), radius: 12)
                }.padding(.bottom, 8)
            }
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }
}

struct OrbitTitles<Actions: View>: View {
    let collection: OrbitCollection
    let current: String
    let select: (OrbitEntry) -> Void
    @ViewBuilder let actions: (OrbitEntry) -> Actions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 102, maximum: 175), spacing: 10)],
                              alignment: .leading, spacing: 17) {
                        ForEach(collection.entries) { entry in
                            Button { select(entry) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Color.orbitInk.aspectRatio(0.70, contentMode: .fit)
                                        .overlay { CardArtwork(url: entry.episode?.stillUrl ?? entry.item.posterUrl ?? entry.image) }
                                        .clipShape(RoundedRectangle(cornerRadius: 14))
                                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
                                            entry.id == current ? Color.orbitMint : .white.opacity(0.12),
                                            lineWidth: entry.id == current ? 2 : 0.6))
                                    Text(entry.caption).font(VelvetFont.display(14)).lineLimit(1)
                                    Text(entry.resume?.label ?? entry.episode?.episodeLabel ?? entry.item.year ?? "")
                                        .font(VelvetFont.body(11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .id(entry.id).buttonStyle(.plain)
                            .contextMenu { actions(entry) }
                        }
                    }.padding(16)
                }
                .onAppear { reader.scrollTo(current, anchor: .center) }
            }
            .navigationTitle(collection.title).navigationBarTitleDisplayMode(.inline)
            .background(Color.orbitInk)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }.presentationDragIndicator(.visible)
    }
}

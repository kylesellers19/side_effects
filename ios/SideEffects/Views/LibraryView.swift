import SwiftUI

struct LibraryView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Group {
            if store.songs.isEmpty { WelcomeView() } else { library }
        }
        .navigationTitle("Library")
    }

    private var library: some View {
        List {
            Section {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        let recent = Array(store.recent.prefix(12))
                        ForEach(Array(recent.enumerated()), id: \.element) { index, id in
                            RecentCard(id: id, recent: recent, index: index)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, 0, for: .scrollContent)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            } header: {
                Text("Recently Added")
                    .font(.title3.bold())
                    .foregroundStyle(Color.primary)
                    .textCase(nil)
            }
            Section {
                row("Songs", "music.note", .songs, store.songs.count)
                row("Albums", "square.stack", .albums, store.albums.count)
                row("Artists", "music.microphone", .artists, store.artists.count)
                row("Genres", "guitars", .genres, store.genres.count)
                row("Favorites", "heart", .favorites, store.favorites.count)
                row("Playlists", "music.note.list", .playlists, store.playlists.count)
            }
        }
        .listStyle(.plain)
    }

    private func row(_ title: String, _ symbol: String, _ route: Route, _ count: Int) -> some View {
        NavigationLink(value: route) {
            HStack {
                Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(.accent) }
                Spacer()
                Text(count, format: .number).foregroundStyle(.secondary)
            }
            .font(.title3)
            .padding(.vertical, 6)
        }
    }
}

private struct RecentCard: View {
    let id: String
    let recent: [String]
    let index: Int
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let track = store.tracks[id] {
            Button { player.play(recent, at: index, from: "Recently Added") } label: {
                VStack(alignment: .leading, spacing: 2) {
                    ArtworkView(artwork: track.artwork, seed: track.album.isEmpty ? track.title : track.album, cornerRadius: 10, pixels: 450)
                        .padding(.bottom, 4)
                    Text(track.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(track.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: typeSize.isAccessibilitySize ? 220 : 142)
            }
            .buttonStyle(.plain)
            .contextMenu { SongActions(id: id) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(track.title), \(track.displayArtist)")
            .accessibilityAddTraits(.isButton)
        }
    }
}

/// The first thing seen on a new phone.
private struct WelcomeView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(AppState.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !store.review.isEmpty {
                    Label("Songs are waiting in the Inbox for a title or artist.", systemImage: "tray.full")
                    Button("Open Inbox") { app.tab = .inbox }.buttonStyle(.bordered)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("No music here yet").font(.title2.bold())
                    Text("Bring your library over from your Mac, or add songs saved on this iPhone. Everything then plays without internet.")
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("From your Mac").font(.headline)
                    Text("Run the exporter on your Mac. Put the Side Effects Library folder it makes in iCloud Drive, or drag it onto Side Effects in Finder with this iPhone connected.")
                        .foregroundStyle(.secondary)
                    button("Import Mac Library", "folder", .library).buttonStyle(.borderedProminent).tint(.buttonFill)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("From this iPhone").font(.headline)
                    button("Import Songs", "music.note", .songs).buttonStyle(.bordered)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func button(_ title: String, _ symbol: String, _ kind: AppState.ImportKind) -> some View {
        Button { app.chooseFiles(kind) } label: { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }
            .controlSize(.large)
            .fontWeight(.semibold)
    }
}

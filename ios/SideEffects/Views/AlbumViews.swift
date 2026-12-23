import SwiftUI

struct AlbumsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 150), spacing: 16, alignment: .top)], spacing: 22) {
                ForEach(store.albums) { album in
                    NavigationLink(value: Route.album(album.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            ArtworkView(artwork: album.artwork, seed: album.title, cornerRadius: 10, pixels: 600)
                                .padding(.bottom, 4)
                            Text(album.title).font(.subheadline.weight(.medium)).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                            Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(20)
        }
        .overlay {
            if store.albums.isEmpty {
                ContentUnavailableView(
                    "No Albums Yet", systemImage: "square.stack",
                    description: Text("Songs appear here once they have an album name. Touch and hold a song, then choose Edit Details."))
            }
        }
        .navigationTitle("Albums")
    }
}

struct AlbumRow: View {
    let album: Album

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(artwork: album.artwork, seed: album.title).frame(width: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).lineLimit(2)
                Text([album.artist, album.year.map { String($0) }].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct AlbumView: View {
    let id: String
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let album = store.albums.first { $0.id == id }
        List {
            if let album {
                header(album)
                let discs = Dictionary(grouping: album.tracks) { store.tracks[$0]?.discNumber ?? 1 }
                if discs.count > 1 {
                    ForEach(discs.keys.sorted(), id: \.self) { disc in
                        Section("Disc \(disc)") {
                            SongRows(songs: discs[disc] ?? [], source: album.title, numbers: true, playlist: album.tracks)
                        }
                    }
                } else {
                    SongRows(songs: album.tracks, source: album.title, numbers: true)
                }
                let total = store.tracks(album.tracks).reduce(0) { $0 + $1.duration }
                Text("^[\(album.tracks.count) song](inflect: true), \(max(1, Int(total / 60))) min")
                    .font(.footnote).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle(album?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // Renaming the album or removing its last song leaves nothing to show here.
        .onChange(of: album == nil) { _, gone in if gone { dismiss() } }
    }

    private func header(_ album: Album) -> some View {
        VStack(spacing: 14) {
            ArtworkView(artwork: album.artwork, seed: album.title, cornerRadius: 14, pixels: 900)
                .frame(maxWidth: 240)
                .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
            VStack(spacing: 4) {
                Text(album.title).font(.title2.bold()).multilineTextAlignment(.center)
                Text([album.artist, album.year.map { String($0) }].compactMap(\.self).joined(separator: " · "))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            PlayButtons(songs: album.tracks, source: album.title)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .listRowSeparator(.hidden)
    }
}

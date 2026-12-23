import SwiftUI

struct SearchView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @State private var text = ""
    @State private var results = LibraryStore.SearchResults()

    var body: some View {
        List {
            if !results.songs.isEmpty {
                // Artists and albums stay within reach below the first songs.
                Section("Songs") { SongRows(songs: Array(results.songs.prefix(50)), source: "Search", playlist: results.songs) }
            }
            if !results.albums.isEmpty {
                Section("Albums") {
                    ForEach(results.albums.prefix(20)) { album in
                        NavigationLink(value: Route.album(album.id)) { AlbumRow(album: album) }
                    }
                }
            }
            if !results.artists.isEmpty {
                Section("Artists") {
                    ForEach(results.artists.prefix(20), id: \.self) { NavigationLink($0, value: Route.artist($0)) }
                }
            }
            if !results.playlists.isEmpty {
                Section("Playlists") {
                    ForEach(results.playlists) { playlist in
                        NavigationLink(value: Route.playlist(playlist.id)) { PlaylistRow(playlist: playlist) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if text.trimmed.isEmpty {
                ContentUnavailableView(
                    "Search Your Library", systemImage: "magnifyingglass",
                    description: Text("Find songs, albums, artists and playlists on this iPhone."))
            } else if results.isEmpty {
                ContentUnavailableView.search(text: text)
            }
        }
        .navigationTitle("Search")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Songs, albums, artists")
        .autocorrectionDisabled()
        .onChange(of: text) { results = store.search(text) }
        .onChange(of: store.songs) { results = store.search(text) }
    }
}

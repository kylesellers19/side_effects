import SwiftUI

struct PlaylistsView: View {
    @Environment(LibraryStore.self) private var store
    @State private var naming = false
    @State private var name = ""
    @State private var deleting: Playlist?

    var body: some View {
        List {
            ForEach(store.playlists) { playlist in
                NavigationLink(value: Route.playlist(playlist.id)) { PlaylistRow(playlist: playlist) }
                    .swipeActions {
                        Button("Delete", systemImage: "trash") { deleting = playlist }.tint(.red)
                    }
            }
            .onMove { store.movePlaylists(from: $0, to: $1) }
        }
        .listStyle(.plain)
        .overlay {
            if store.playlists.isEmpty {
                ContentUnavailableView {
                    Label("No Playlists Yet", systemImage: "music.note.list")
                } description: {
                    Text("Playlists from your Mac appear here after an import. You can also make one now.")
                } actions: {
                    Button("New Playlist") { startNaming() }.buttonStyle(.borderedProminent).tint(.buttonFill)
                }
            }
        }
        .navigationTitle("Playlists")
        .toolbar {
            if store.playlists.count > 1 { EditButton() }
            Button("New Playlist", systemImage: "plus") { startNaming() }
        }
        .playlistNaming("New Playlist", isPresented: $naming, name: $name) { store.createPlaylist($0) }
        .playlistDeletion($deleting) { store.deletePlaylist($0.id) }
    }

    private func startNaming() {
        name = ""
        naming = true
    }
}

struct PlaylistRow: View {
    let playlist: Playlist
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let songs = store.tracks(playlist.tracks)
        HStack(spacing: 12) {
            ArtworkView(artwork: songs.lazy.compactMap(\.artwork).first, seed: playlist.name).frame(width: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).lineLimit(2)
                Text("^[\(songs.count) song](inflect: true)").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct PlaylistView: View {
    let id: String
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var name = ""
    @State private var deleting: Playlist?

    var body: some View {
        let playlist = store.playlists.first { $0.id == id }
        // Songs still waiting in the Inbox aren't shown until they are reviewed.
        let songs = (playlist?.tracks ?? []).filter { store.tracks[$0] != nil }
        List {
            if let playlist, !songs.isEmpty {
                PlayButtons(songs: songs, source: playlist.name)
                SongRowsEditable(songs: songs, source: playlist.name) { changed in
                    store.editPlaylist(id) { list in
                        list.tracks = changed + list.tracks.filter { store.tracks[$0] == nil }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if songs.isEmpty {
                ContentUnavailableView(
                    "This Playlist Is Empty", systemImage: "music.note.list",
                    description: Text("Touch and hold any song, then choose Add to Playlist."))
            }
        }
        .navigationTitle(playlist?.name ?? "")
        .toolbar {
            if !songs.isEmpty { EditButton() }
            Menu("More", systemImage: "ellipsis") {
                Button("Rename…", systemImage: "pencil") {
                    name = playlist?.name ?? ""
                    renaming = true
                }
                Button("Delete Playlist…", systemImage: "trash", role: .destructive) { deleting = playlist }
            }
        }
        .playlistNaming("Rename Playlist", isPresented: $renaming, name: $name) { name in
            store.editPlaylist(id) { $0.name = name }
        }
        .playlistDeletion($deleting) {
            store.deletePlaylist($0.id)
            dismiss()
        }
    }
}

private struct SongRowsEditable: View {
    let songs: [String]
    let source: String
    let change: ([String]) -> Void
    @Environment(Player.self) private var player

    var body: some View {
        ForEach(occurrences(songs)) { row in
            SongRow(id: row.song) { player.play(songs, at: row.index, from: source) }
        }
        .onMove { offsets, destination in
            var list = songs
            list.move(from: offsets, to: destination)
            change(list)
        }
        .onDelete { offsets in
            change(songs.enumerated().filter { !offsets.contains($0.offset) }.map(\.element))
        }
    }
}

struct AddToPlaylistView: View {
    let tracks: [String]
    @Environment(LibraryStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Button("New Playlist…", systemImage: "plus") {
                    name = ""
                    naming = true
                }
                ForEach(store.playlists) { playlist in
                    Button {
                        store.editPlaylist(playlist.id) { $0.tracks += tracks }
                        done(playlist.name)
                    } label: {
                        HStack {
                            PlaylistRow(playlist: playlist)
                            Spacer()
                            if tracks.allSatisfy(playlist.tracks.contains) {
                                Text("Already added").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .playlistNaming("New Playlist", isPresented: $naming, name: $name) { name in
                store.createPlaylist(name, tracks: tracks)
                done(name)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func done(_ name: String) {
        dismiss()
        app.show("Added to \(name)")
    }
}

private extension View {
    func playlistNaming(_ title: String, isPresented: Binding<Bool>, name: Binding<String>, save: @escaping (String) -> Void) -> some View {
        alert(title, isPresented: isPresented) {
            TextField("Name", text: name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = name.wrappedValue.trimmed
                if !trimmed.isEmpty { save(trimmed) }
            }
            .disabled(name.wrappedValue.trimmed.isEmpty)
        }
    }

    func playlistDeletion(_ playlist: Binding<Playlist?>, delete: @escaping (Playlist) -> Void) -> some View {
        alert(
            "Delete “\(playlist.wrappedValue?.name ?? "")”?",
            isPresented: Binding(get: { playlist.wrappedValue != nil }, set: { if !$0 { playlist.wrappedValue = nil } }),
            presenting: playlist.wrappedValue
        ) { item in
            Button("Delete Playlist", role: .destructive) { delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its songs stay in your library. A playlist from your Mac comes back the next time you import.")
        }
    }
}

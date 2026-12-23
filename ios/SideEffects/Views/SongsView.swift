import SwiftUI

struct SongsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("songSort") private var sort = SongSort.title

    private struct Group: Identifiable {
        let id: String
        var songs: [String]
    }

    var body: some View {
        let songs = store.sortedSongs(sort)
        let groups = sort == .added ? [] : letters(songs)
        ScrollViewReader { scroll in
            List {
                PlayButtons(songs: songs, source: "Songs")
                if sort == .added {
                    SongRows(songs: songs, source: "Songs")
                } else {
                    ForEach(groups) { group in
                        Section(group.id) { SongRows(songs: group.songs, source: "Songs", playlist: songs) }
                            .id(group.id)
                    }
                }
            }
            .listStyle(.plain)
            .contentMargins(.trailing, showsIndex(groups) ? 14 : 0, for: .scrollContent)
            .overlay(alignment: .trailing) {
                if showsIndex(groups) {
                    LetterIndex(letters: groups.map(\.id)) { scroll.scrollTo($0, anchor: .top) }
                }
            }
        }
        .navigationTitle("Songs")
        .toolbar {
            Menu {
                Picker("Sort By", selection: $sort) {
                    ForEach(SongSort.allCases) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
        }
    }

    private func showsIndex(_ groups: [Group]) -> Bool { groups.count > 5 && !typeSize.isAccessibilitySize }

    private func letters(_ songs: [String]) -> [Group] {
        var groups: [Group] = []
        var positions: [String: Int] = [:]
        for id in songs {
            guard let track = store.tracks[id] else { continue }
            let first = (sort == .artist ? track.artist : track.title).sortKey.first
            let letter = first.map { $0.isLetter ? String($0).uppercased() : "#" } ?? "#"
            if let position = positions[letter] {
                groups[position].songs.append(id)
            } else {
                positions[letter] = groups.count
                groups.append(Group(id: letter, songs: [id]))
            }
        }
        return groups
    }
}

/// Slide along the letters to jump through a long list.
private struct LetterIndex: View {
    let letters: [String]
    let jump: (String) -> Void
    @State private var current: String?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(letters, id: \.self) { letter in
                Text(letter)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.accent)
                    .frame(width: 22, height: 15)
            }
        }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            let letter = letters[min(max(0, Int(drag.location.y / 15)), letters.count - 1)]
            guard letter != current else { return }
            current = letter
            jump(letter)
        }.onEnded { _ in current = nil })
        .sensoryFeedback(.selection, trigger: current) { _, new in new != nil }
        // VoiceOver moves by the section headings instead.
        .accessibilityHidden(true)
    }
}

struct FavoritesView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let songs = store.favorites
        List {
            if !songs.isEmpty {
                PlayButtons(songs: songs, source: "Favorites")
                SongRows(songs: songs, source: "Favorites")
            }
        }
        .listStyle(.plain)
        .overlay {
            if songs.isEmpty {
                ContentUnavailableView(
                    "No Favorites Yet", systemImage: "heart",
                    description: Text("Tap the heart while a song is playing, or touch and hold a song and choose Favorite."))
            }
        }
        .navigationTitle("Favorites")
    }
}

/// Artists or genres.
struct GroupsView: View {
    enum Kind { case artists, genres }
    let kind: Kind
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let groups = kind == .artists ? store.artists : store.genres
        List(groups, id: \.name) { group in
            NavigationLink(value: kind == .artists ? Route.artist(group.name) : .genre(group.name)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name)
                    Text("^[\(group.tracks.count) song](inflect: true)").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .listStyle(.plain)
        .overlay {
            if groups.isEmpty {
                ContentUnavailableView(
                    kind == .artists ? "No Artists Yet" : "No Genres Yet",
                    systemImage: kind == .artists ? "music.microphone" : "guitars",
                    description: Text("Touch and hold a song, then choose Edit Details to fill this in."))
            }
        }
        .navigationTitle(kind == .artists ? "Artists" : "Genres")
    }
}

struct ArtistView: View {
    let name: String
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let songs = store.artists.first { $0.name.searchKey == name.searchKey }?.tracks ?? []
        let albums = store.albums(by: name)
        List {
            PlayButtons(songs: songs, source: name)
            if !albums.isEmpty {
                Section("Albums") {
                    ForEach(albums) { album in
                        NavigationLink(value: Route.album(album.id)) { AlbumRow(album: album) }
                    }
                }
            }
            Section("Songs") { SongRows(songs: songs, source: name) }
        }
        .listStyle(.plain)
        .navigationTitle(name)
    }
}

struct GenreView: View {
    let name: String
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let songs = store.genres.first { $0.name == name }?.tracks ?? []
        List {
            PlayButtons(songs: songs, source: name)
            SongRows(songs: songs, source: name)
        }
        .listStyle(.plain)
        .navigationTitle(name)
    }
}

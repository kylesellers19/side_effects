import Foundation
import Observation
import os

let log = Logger(subsystem: "com.kylesellers.sideeffects", category: "app")

enum SongSort: String, CaseIterable, Identifiable {
    case title = "Title", artist = "Artist", added = "Date Added"
    var id: String { rawValue }
}

/// The library in memory, with ready-made lists for the screens. Every change is saved to disk.
@MainActor @Observable
final class LibraryStore {
    let storage: Storage

    private(set) var tracks: [String: Track] = [:]
    private(set) var playlists: [Playlist] = []
    private(set) var review: [ReviewItem] = []

    // Lists of track ids, rebuilt when songs or their details change.
    private(set) var songs: [String] = []
    private(set) var songsByArtist: [String] = []
    private(set) var recent: [String] = []
    private(set) var albums: [Album] = []
    private(set) var artists: [(name: String, tracks: [String])] = []
    private(set) var genres: [(name: String, tracks: [String])] = []

    /// Set when the saved library couldn't be read or written, and shown to the user.
    var problem: String?

    @ObservationIgnored private var searchText: [String: String] = [:]
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let writer = LibraryWriter()

    init(storage: Storage = .standard) {
        self.storage = storage
        do {
            try storage.prepare()
        } catch {
            problem = "Side Effects couldn't create its library on this iPhone. Check that there is free space."
        }
        load()
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storage.library.path) else { return }
        do {
            let data = try JSONDecoder().decode(LibraryData.self, from: Data(contentsOf: storage.library))
            tracks = Dictionary(data.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            playlists = data.playlists
            review = data.review
            rebuild()
        } catch {
            // Keep the unreadable file, so nothing is lost by saving over it.
            log.error("Library could not be read: \(error)")
            let kept = storage.root.appending(path: "library-unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: storage.library, to: kept)
            problem = "Your saved library couldn't be opened. Import it again from your Mac. The music already copied will be reused."
        }
    }

    // MARK: Saving

    private func save() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { await saveNow() }
        }
    }

    func saveNow() async {
        saveTask?.cancel()
        let data = LibraryData(tracks: Array(tracks.values), playlists: playlists, review: review)
        do {
            try await writer.write(data, to: storage.library)
        } catch {
            log.error("Library could not be saved: \(error)")
            problem = "Your latest changes couldn't be saved. Check that this iPhone has free space."
        }
    }

    // MARK: Lists

    func tracks(_ ids: [String]) -> [Track] { ids.compactMap { tracks[$0] } }

    func sortedSongs(_ sort: SongSort) -> [String] {
        switch sort {
        case .title: songs
        case .artist: songsByArtist
        case .added: recent
        }
    }

    var favorites: [String] { songs.filter { tracks[$0]?.loved == true } }

    func album(of track: Track) -> Album? {
        track.album.isEmpty ? nil : albums.first { $0.id == Self.albumKey(track) }
    }

    func albums(by artist: String) -> [Album] {
        let songs = Set(artists.first { $0.name == artist }?.tracks ?? [])
        return albums.filter { !songs.isDisjoint(with: $0.tracks) }
    }

    private static func albumKey(_ track: Track) -> String {
        let artist = track.albumArtists.isEmpty ? track.artists.first ?? "" : track.albumArtists.joined(separator: "\u{1f}")
        return track.album.searchKey + "\u{1f}" + artist.searchKey
    }

    private func rebuild() {
        let all = Array(tracks.values)
        let titleKeys = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.title.sortKey) })
        let byTitle = all.map { (key: titleKeys[$0.id]!, track: $0) }
            .sorted { ($0.key, $0.track.id) < ($1.key, $1.track.id) }.map(\.track)
        songs = byTitle.map(\.id)
        songsByArtist = byTitle.map { (key: $0.artist.sortKey, album: $0.album.sortKey, track: $0) }
            .sorted {
                ($0.key.isEmpty ? 1 : 0, $0.key, $0.album, $0.track.discNumber ?? 0, $0.track.trackNumber ?? 0)
                    < ($1.key.isEmpty ? 1 : 0, $1.key, $1.album, $1.track.discNumber ?? 0, $1.track.trackNumber ?? 0)
            }.map(\.track.id)
        recent = all.sorted { ($0.addedAt, $0.id) > ($1.addedAt, $1.id) }.map(\.id)

        albums = Dictionary(grouping: byTitle.filter { !$0.album.isEmpty }, by: Self.albumKey).map { key, tracks in
            let ordered = tracks.sorted {
                ($0.discNumber ?? 1, $0.trackNumber ?? .max, titleKeys[$0.id]!) < ($1.discNumber ?? 1, $1.trackNumber ?? .max, titleKeys[$1.id]!)
            }
            let first = ordered[0]
            return Album(
                id: key, title: first.album,
                artist: first.albumArtists.isEmpty ? first.artists.first ?? "Unknown Artist" : first.albumArtist,
                year: ordered.lazy.compactMap(\.year).first,
                artwork: ordered.lazy.compactMap(\.artwork).first,
                tracks: ordered.map(\.id))
        }.map { (key: $0.title.sortKey, album: $0) }.sorted { ($0.key, $0.album.id) < ($1.key, $1.album.id) }.map(\.album)

        artists = Self.group(byTitle) { $0.artists + $0.albumArtists }
        genres = Self.group(byTitle, by: \.genres)
        searchText = Dictionary(uniqueKeysWithValues: all.map {
            ($0.id, ([$0.title, $0.album] + $0.artists + $0.albumArtists).joined(separator: "\n").searchKey)
        })
    }

    /// Groups songs under each of their artists or genres, treating different capitalization as the same name.
    private static func group(_ tracks: [Track], by names: (Track) -> [String]) -> [(name: String, tracks: [String])] {
        var groups: [String: (name: String, tracks: [String])] = [:]
        for track in tracks {
            var seen = Set<String>()
            for name in names(track) where !name.isEmpty && seen.insert(name.searchKey).inserted {
                groups[name.searchKey, default: (name, [])].tracks.append(track.id)
            }
        }
        return groups.values.map { (key: $0.name.sortKey, group: $0) }.sorted { $0.key < $1.key }.map(\.group)
    }

    // MARK: Search

    struct SearchResults {
        var songs: [String] = []
        var albums: [Album] = []
        var artists: [String] = []
        var playlists: [Playlist] = []
        var isEmpty: Bool { songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty }
    }

    func search(_ text: String) -> SearchResults {
        let words = text.searchKey.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return SearchResults() }
        func matches(_ text: String) -> Bool { words.allSatisfy { text.contains($0) } }
        // Songs whose own title matches come before songs found by artist or album.
        let found = songs.filter { matches(searchText[$0] ?? "") }
        let byTitle = Set(found.filter { matches(tracks[$0]?.title.searchKey ?? "") })
        return SearchResults(
            songs: found.filter(byTitle.contains) + found.filter { !byTitle.contains($0) },
            albums: albums.filter { matches("\($0.title) \($0.artist)".searchKey) },
            artists: artists.map(\.name).filter { matches($0.searchKey) },
            playlists: playlists.filter { matches($0.name.searchKey) })
    }

    // MARK: Changing songs

    func toggleLoved(_ id: String) {
        guard let loved = tracks[id]?.loved else { return }
        tracks[id]?.loved = !loved
        tracks[id]?.lovedOnPhone = true
        save()
    }

    func countPlay(_ id: String) {
        guard tracks[id] != nil else { return }
        tracks[id]?.phonePlays += 1
        tracks[id]?.lastPlayedAt = .now
        save()
    }

    func update(_ changed: [Track]) {
        for track in changed where tracks[track.id] != nil { tracks[track.id] = track }
        rebuild()
        save()
    }

    /// Removes songs and their audio from this iPhone only.
    func remove(_ ids: Set<String>) {
        for id in ids {
            guard let track = tracks.removeValue(forKey: id) else { continue }
            try? FileManager.default.removeItem(at: storage.audioFile(track))
        }
        for index in playlists.indices where !ids.isDisjoint(with: playlists[index].tracks) {
            playlists[index].tracks.removeAll(where: ids.contains)
        }
        rebuild()
        removeUnusedArtwork()
        save()
    }

    private func removeUnusedArtwork() {
        let used = Set((Array(tracks.values) + review.map(\.track)).compactMap(\.artwork))
        let files = (try? FileManager.default.contentsOfDirectory(at: storage.artwork, includingPropertiesForKeys: nil)) ?? []
        for file in files where !used.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Inbox

    /// Adds reviewed songs to the library.
    func accept(_ reviewed: [Track]) {
        let ids = Set(reviewed.map(\.id))
        review.removeAll { ids.contains($0.id) }
        for track in reviewed { tracks[track.id] = track }
        rebuild()
        save()
    }

    func discardReview(_ ids: Set<String>) {
        for item in review where ids.contains(item.id) {
            try? FileManager.default.removeItem(at: storage.audioFile(item.track))
        }
        review.removeAll { ids.contains($0.id) }
        removeUnusedArtwork()
        save()
    }

    // MARK: Importing

    func contains(_ id: String) -> Bool { tracks[id] != nil || review.contains { $0.id == id } }

    /// Adds newly copied songs. Songs without a title or artist wait in the Inbox.
    func add(_ batch: [ImportedSong]) {
        for song in batch where !contains(song.track.id) {
            if song.needsReview {
                review.append(ReviewItem(track: song.track, originalName: song.originalName))
            } else {
                tracks[song.track.id] = song.track
            }
        }
        rebuild()
        save()
    }

    /// Updates songs already here from a newer Mac export, keeping what was changed on the iPhone.
    func merge(_ songs: [Manifest.Song]) {
        for song in songs {
            guard var track = tracks[song.id] else { continue }
            track.merge(song)
            tracks[song.id] = track
        }
        rebuild()
        save()
    }

    func setArtwork(_ artwork: String, for id: String) {
        guard tracks[id] != nil, tracks[id]?.artwork != artwork else { return }
        tracks[id]?.artwork = artwork
        rebuild()
        save()
    }

    /// Mac playlists keep their identity, so importing again updates them instead of adding copies.
    func mergePlaylists(_ lists: [Manifest.List]) {
        for list in lists {
            let id = "mac:\(list.id)"
            let songs = list.tracks.filter { contains($0) }
            if let index = playlists.firstIndex(where: { $0.id == id }) {
                guard !playlists[index].editedOnPhone else { continue }
                playlists[index].name = list.name
                playlists[index].tracks = songs
            } else {
                playlists.append(Playlist(id: id, name: list.name, tracks: songs))
            }
        }
        save()
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(_ name: String, tracks: [String] = []) -> Playlist {
        let playlist = Playlist(id: UUID().uuidString, name: name, tracks: tracks, editedOnPhone: true)
        playlists.append(playlist)
        save()
        return playlist
    }

    func editPlaylist(_ id: String, _ change: (inout Playlist) -> Void) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[index])
        playlists[index].editedOnPhone = true
        save()
    }

    func deletePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func movePlaylists(from offsets: IndexSet, to destination: Int) {
        playlists.move(from: offsets, to: destination)
        save()
    }
}

/// Writes one snapshot at a time, in order, away from the main thread.
private actor LibraryWriter {
    func write(_ data: LibraryData, to file: URL) throws {
        try JSONEncoder().encode(data).write(to: file, options: .atomic)
    }
}

extension Track {
    /// Details corrected on the Mac replace the ones here. Favorites and plays made on the iPhone are kept.
    mutating func merge(_ song: Manifest.Song) {
        // Without an artist the Mac hasn't identified the song, so details filled in here are better.
        if !song.needsReview {
            title = song.title
            artists = song.artists
            albumArtists = song.albumArtists
            album = song.album
            genres = song.genres
            trackNumber = song.trackNumber ?? trackNumber
            discNumber = song.discNumber ?? discNumber
            year = song.year ?? year
        }
        macPlays = song.playCount
        rating = song.rating
        if !lovedOnPhone { loved = song.loved }
        if let played = song.lastPlayedAt.map(Date.init(timeIntervalSince1970:)) {
            lastPlayedAt = max(played, lastPlayedAt ?? .distantPast)
        }
    }
}

extension Manifest.Song {
    var needsReview: Bool { title.trimmed.isEmpty || artists.allSatisfy(\.trimmed.isEmpty) }
}

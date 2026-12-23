import Foundation
import Testing
@testable import SideEffects

@MainActor
final class ImportTests {
    private let folder: URL
    private let store: LibraryStore
    private let importer: Importer

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "export/audio"), withIntermediateDirectories: true)
        store = LibraryStore(storage: Storage(root: folder.appending(path: "app", directoryHint: .isDirectory)))
        importer = Importer(store: store)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private var export: URL { folder.appending(path: "export", directoryHint: .isDirectory) }

    /// Adds a tone to the export and returns its entry for the manifest.
    private func song(_ title: String, pitch: Double, artists: [String] = ["Someone"], loved: Bool = false, plays: Int = 0) throws -> [String: Any] {
        let tone = folder.appending(path: "\(UUID().uuidString).wav")
        try DemoLibrary.writeTone(to: tone, pitch: pitch, seconds: 1)
        let id = try ImportFiles.hash(tone)
        try FileManager.default.moveItem(at: tone, to: export.appending(path: "audio/\(id).wav"))
        return [
            "id": id, "file": "audio/\(id).wav", "artwork": NSNull(), "title": title, "artists": artists, "albumArtists": [],
            "album": "Album", "genres": ["Rock"], "trackNumber": 1, "discNumber": NSNull(), "year": 2020, "duration": 1.0, "size": 1000,
            "addedAt": 1_700_000_000, "lastPlayedAt": NSNull(), "playCount": plays, "rating": NSNull(), "loved": loved,
        ]
    }

    private func write(_ songs: [[String: Any]], playlists: [[String: Any]] = [], version: Int = 1) throws {
        let manifest: [String: Any] = ["formatVersion": version, "exportedAt": "", "tracks": songs, "playlists": playlists]
        try JSONSerialization.data(withJSONObject: manifest).write(to: export.appending(path: "manifest.json"))
    }

    @discardableResult
    private func importAll(_ url: URL? = nil) async -> ImportSummary {
        importer.start([url ?? export])
        await importer.finish()
        return importer.summary ?? ImportSummary()
    }

    private func id(_ song: [String: Any]) -> String { song["id"] as! String }

    @Test func importsAndSurvivesRestart() async throws {
        let one = try song("One", pitch: 200, artists: ["Beyoncé", "Someone"], loved: true, plays: 4)
        let two = try song("Two", pitch: 300)
        try write([one, two], playlists: [["id": "7", "name": "Mix", "tracks": [id(two), id(one)]]])
        let summary = await importAll()
        #expect(summary.added == 2)
        #expect(summary.failures.isEmpty)

        let reopened = LibraryStore(storage: store.storage)
        let track = try #require(reopened.tracks[id(one)])
        #expect(track.artists == ["Beyoncé", "Someone"])
        #expect(track.loved)
        #expect(track.plays == 4)
        #expect(abs(track.duration - 1) < 0.01)
        #expect(FileManager.default.fileExists(atPath: reopened.storage.audioFile(track).path))
        #expect(reopened.playlists.first?.tracks == [id(two), id(one)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.storage.staging.path).isEmpty)
        #expect(try reopened.storage.audio.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func importingAgainKeepsWhatChangedOnThePhone() async throws {
        var one = try song("Old Title", pitch: 200, plays: 3)
        try write([one], playlists: [["id": "7", "name": "Mix", "tracks": [id(one)]], ["id": "8", "name": "Other", "tracks": [id(one)]]])
        await importAll()
        store.toggleLoved(id(one))
        store.countPlay(id(one))
        store.editPlaylist("mac:7") { $0.name = "Renamed Here" }

        one["title"] = "New Title"
        one["playCount"] = 5
        try write([one], playlists: [["id": "7", "name": "Mix", "tracks": [id(one)]], ["id": "8", "name": "Newer", "tracks": []]])
        let summary = await importAll()
        #expect(summary.updated == 1)
        #expect(summary.added == 0)
        let track = try #require(store.tracks[id(one)])
        #expect(track.title == "New Title")
        #expect(track.loved)
        #expect(track.plays == 6)
        #expect(store.songs.count == 1)
        #expect(store.playlists.map(\.name) == ["Renamed Here", "Newer"])
    }

    @Test func damagedAndMissingFilesDoNotStopTheRest() async throws {
        let good = try song("Good", pitch: 200)
        let changed = try song("Changed", pitch: 300)
        let missing = try song("Missing", pitch: 400)
        var unsafe = try song("Unsafe", pitch: 500)
        try Data("other".utf8).write(to: export.appending(path: "audio/\(id(changed)).wav"))
        try FileManager.default.removeItem(at: export.appending(path: "audio/\(id(missing)).wav"))
        unsafe["id"] = "../../outside"
        try write([changed, missing, unsafe, good])
        let summary = await importAll()
        #expect(summary.failures.map(\.name) == ["Changed", "Missing", "Unsafe"])
        #expect(summary.added == 1)
        #expect(store.songs == [id(good)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.storage.audio.path).count == 1)
    }

    @Test func cancellingKeepsFinishedSongsAndCanContinue() async throws {
        let songs = try (0..<30).map { try song("Song \($0)", pitch: 200 + Double($0) * 10) }
        try write(songs)
        importer.start([export])
        while store.songs.isEmpty, importer.isRunning { try await Task.sleep(for: .milliseconds(1)) }
        importer.cancel()
        await importer.finish()
        #expect(importer.summary?.cancelled == true)
        #expect(store.songs.count >= 25)
        let summary = await importAll()
        #expect(!summary.cancelled)
        #expect(store.songs.count == 30)
    }

    @Test func looseSongsWaitForReview() async throws {
        let loose = folder.appending(path: "loose", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: loose, withIntermediateDirectories: true)
        let file = loose.appending(path: "LGP QUA - Ruthless ft. Zah Sosaa Produced by Jahlil beats.wav")
        try DemoLibrary.writeTone(to: file, pitch: 200, seconds: 1)
        try Data("x".utf8).write(to: loose.appending(path: "Broken.mp3"))
        let before = try ImportFiles.hash(file)

        let summary = await importAll(loose)
        #expect(summary.needReview == 1)
        #expect(summary.failures.map(\.name) == ["Broken.mp3"])
        #expect(store.songs.isEmpty)
        let item = try #require(store.review.first)
        #expect(item.track.title == "Ruthless ft. Zah Sosaa")
        #expect(item.track.artists == ["LGP QUA"])
        #expect(try ImportFiles.hash(file) == before)

        store.accept([item.track])
        #expect(store.review.isEmpty)
        #expect(store.songs == [item.id])
        #expect(await importAll(file).alreadyHere == 1)
    }

    @Test func detailsFilledInHereSurviveAnUnidentifiedMacSong() async throws {
        let unknown = try song("file name", pitch: 200, artists: [])
        try write([unknown])
        #expect(await importAll().needReview == 1)
        var track = try #require(store.review.first?.track)
        track.title = "Right Title"
        track.artists = ["Right Artist"]
        store.accept([track])
        await importAll()
        #expect(store.tracks[id(unknown)]?.title == "Right Title")
    }

    @Test func explainsAnUnusableLibrary() async throws {
        try write([], version: 2)
        #expect(await importAll().stopped?.contains("newer exporter") == true)
        try Data("{".utf8).write(to: export.appending(path: "manifest.json"))
        #expect(await importAll().stopped?.contains("damaged") == true)
        try FileManager.default.removeItem(at: export.appending(path: "manifest.json"))
        #expect(await importAll().stopped?.contains("No music") == true)
    }

    @Test func removingDeletesOnlyTheCopy() async throws {
        let one = try song("One", pitch: 200)
        try write([one], playlists: [["id": "7", "name": "Mix", "tracks": [id(one)]]])
        await importAll()
        let copy = store.storage.audioFile(try #require(store.tracks[id(one)]))
        store.remove([id(one)])
        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(FileManager.default.fileExists(atPath: export.appending(path: "audio/\(id(one)).wav").path))
        #expect(store.playlists.first?.tracks.isEmpty == true)
    }

    @Test func unreadableLibraryIsKept() async throws {
        let one = try song("One", pitch: 200)
        try write([one])
        await importAll()
        try Data("broken".utf8).write(to: store.storage.library)
        let reopened = LibraryStore(storage: store.storage)
        #expect(reopened.problem != nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.storage.root.path)
        #expect(names.contains { $0.hasPrefix("library-unreadable") })
    }
}

@MainActor
struct LibraryStoreTests {
    private func store(_ tracks: [Track]) -> LibraryStore {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let store = LibraryStore(storage: Storage(root: folder))
        store.add(tracks.map { ImportedSong(track: $0, originalName: "", needsReview: false) })
        return store
    }

    private func track(_ id: String, _ title: String, _ artist: String, album: String = "", number: Int? = nil) -> Track {
        var track = Track(id: id, fileExtension: "mp3", title: title)
        track.artists = [artist]
        track.album = album
        track.trackNumber = number
        return track
    }

    @Test func sortsAndGroups() {
        let store = store([
            track("1", "The Zebra", "Éclair", album: "Mix", number: 2),
            track("2", "apple", "eclair", album: "Mix", number: 1),
            track("3", "Banana", "Other", album: "Mix", number: 1),
        ])
        #expect(store.songs == ["2", "3", "1"])
        #expect(store.artists.count == 2)
        // The same album name by another artist is another album.
        #expect(store.albums.map(\.tracks).sorted { $0.count > $1.count } == [["2", "1"], ["3"]])
    }

    @Test func searchIgnoresCaseAndAccents() {
        let store = store([track("1", "Halo", "Beyoncé", album: "Fierce"), track("2", "Beyonce Tribute", "Someone")])
        #expect(store.search("beyonce").songs == ["2", "1"])
        #expect(store.search("HALO bey").songs == ["1"])
        #expect(store.search("beyonce").artists == ["Beyoncé"])
        #expect(store.search("nothing").isEmpty)
        #expect(store.search("  ").isEmpty)
    }

    @Test func staysFastWithFiveThousandSongs() {
        let songs = (0..<5000).map { track("\($0)", "Song number \($0)", "Artist \($0 % 300)", album: "Album \($0 % 600)") }
        let clock = ContinuousClock()
        var store: LibraryStore!
        let build = clock.measure { store = self.store(songs) }
        let search = clock.measure { _ = store.search("artist 12") }
        let heart = clock.measure { store.toggleLoved("42") }
        print("5,000 songs: build \(build), search \(search), favorite \(heart)")
        #expect(search < .milliseconds(200))
        #expect(heart < .milliseconds(50))
    }
}

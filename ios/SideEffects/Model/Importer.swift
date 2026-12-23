import AVFoundation
import CryptoKit
import ImageIO
import Observation
import UniformTypeIdentifiers

struct ImportedSong: Sendable {
    var track: Track
    var originalName: String
    var needsReview: Bool
}

struct ImportFailure: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let reason: String
}

struct ImportSummary {
    var added = 0
    var updated = 0
    var alreadyHere = 0
    var needReview = 0
    var failures: [ImportFailure] = []
    var cancelled = false
    /// A problem that stopped the whole import.
    var stopped: String?
}

struct ImportProblem: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

/// Copies music into the app. Originals are only ever read.
@MainActor @Observable
final class Importer {
    struct Progress {
        var name = ""
        var done = 0
        var total = 0
    }

    private(set) var progress: Progress?
    private(set) var summary: ImportSummary?
    var isRunning: Bool { progress != nil }

    private let store: LibraryStore
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var waiting: [URL] = []

    init(store: LibraryStore) {
        self.store = store
    }

    func start(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        // Something shared to the app while another import is running waits for its turn.
        guard !isRunning else { return waiting.append(contentsOf: urls) }
        summary = nil
        progress = Progress()
        task = Task {
            let result = await run(urls)
            await store.saveNow()
            summary = result
            progress = nil
            let next = waiting
            waiting = []
            if !result.cancelled { start(next) }
        }
    }

    func cancel() { task?.cancel() }
    func clearSummary() { summary = nil }

    func fail(_ reason: String) { summary = ImportSummary(stopped: reason) }

    /// Waits for the current import. Used by tests.
    func finish() async { await task?.value }

    private func run(_ urls: [URL]) async -> ImportSummary {
        var summary = ImportSummary()
        let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
        do {
            var songs: [URL] = []
            for url in urls {
                if let library = ImportFiles.exportedLibrary(in: url) {
                    try await importLibrary(library, &summary)
                } else {
                    songs += await ImportFiles.audioFiles(in: url)
                }
            }
            if !songs.isEmpty {
                try await importSongs(songs, &summary)
            } else if summary.added + summary.updated + summary.failures.count == 0 {
                summary.stopped = "No music was found there. Choose audio files, or the Side Effects Library folder made on your Mac."
            }
        } catch is CancellationError {
            summary.cancelled = true
        } catch let problem as ImportProblem {
            summary.stopped = problem.reason
        } catch {
            summary.stopped = error.localizedDescription
        }
        return summary
    }

    // MARK: A library exported from the Mac

    private func importLibrary(_ folder: URL, _ summary: inout ImportSummary) async throws {
        let manifest = try await ImportFiles.manifest(in: folder)
        let known = manifest.tracks.filter { store.contains($0.id) }
        let new = manifest.tracks.filter { !store.contains($0.id) }
        try ImportFiles.checkSpace(for: new.reduce(0) { $0 + max(0, $1.size) }, from: folder)

        store.merge(known)
        summary.updated += known.count
        for song in known where song.artwork != nil && store.tracks[song.id]?.artwork == nil && store.tracks[song.id] != nil {
            if let artwork = await ImportFiles.artwork(for: song, in: folder, storage: store.storage) {
                store.setArtwork(artwork, for: song.id)
            }
        }

        var batch: [ImportedSong] = []
        // Whatever happens, songs already copied are kept.
        defer {
            save(&batch, &summary)
            store.mergePlaylists(manifest.playlists)
        }
        progress = Progress(done: 0, total: new.count)
        for (index, song) in new.enumerated() {
            try Task.checkCancellation()
            progress = Progress(name: song.title, done: index, total: new.count)
            do {
                batch.append(try await ImportFiles.copy(song, from: folder, to: store.storage))
            } catch let problem as ImportProblem {
                summary.failures.append(ImportFailure(name: song.title, reason: problem.reason))
            }
            if batch.count >= 25 { save(&batch, &summary) }
        }
    }

    // MARK: Single songs

    private func importSongs(_ files: [URL], _ summary: inout ImportSummary) async throws {
        try ImportFiles.checkSpace(for: files.reduce(0) { $0 + ImportFiles.size($1) }, from: files[0])
        var batch: [ImportedSong] = []
        defer { save(&batch, &summary) }
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            progress = Progress(name: file.deletingPathExtension().lastPathComponent, done: index, total: files.count)
            do {
                let song = try await ImportFiles.copy(file, to: store.storage)
                if store.contains(song.track.id) || batch.contains(where: { $0.track.id == song.track.id }) {
                    summary.alreadyHere += 1
                } else {
                    batch.append(song)
                }
            } catch let problem as ImportProblem {
                summary.failures.append(ImportFailure(name: file.lastPathComponent, reason: problem.reason))
            }
            if batch.count >= 25 { save(&batch, &summary) }
        }
    }

    private func save(_ batch: inout [ImportedSong], _ summary: inout ImportSummary) {
        guard !batch.isEmpty else { return }
        store.add(batch)
        summary.needReview += batch.filter(\.needsReview).count
        summary.added += batch.filter { !$0.needsReview }.count
        batch = []
    }
}

/// The file work behind an import. Runs away from the main thread.
enum ImportFiles {
    static let extensions: Set<String> = ["mp3", "m4a", "aac", "alac", "flac", "wav", "aif", "aiff"]
    private static let damaged = "It is damaged, or isn't a kind of audio this iPhone can play."

    // MARK: Finding music

    /// Accepts the exported folder itself or a folder that contains it.
    static func exportedLibrary(in url: URL) -> URL? {
        [url, url.appending(path: "Side Effects Library")].first {
            FileManager.default.fileExists(atPath: $0.appending(path: "manifest.json").path)
        }
    }

    static func audioFiles(in url: URL) async -> [URL] {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        guard isFolder.boolValue else { return [url] }
        let found = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return (found?.allObjects as? [URL] ?? [])
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Music copied onto the iPhone with Finder or the Files app.
    static var sharedFolder: URL { .documentsDirectory }

    static func sharedFolderHasMusic() async -> Bool {
        if exportedLibrary(in: sharedFolder) != nil { return true }
        return await !audioFiles(in: sharedFolder).isEmpty
    }

    static func manifest(in folder: URL) async throws -> Manifest {
        let data: Data
        do {
            data = try coordinated(folder.appending(path: "manifest.json")) { try Data(contentsOf: $0) }
        } catch {
            throw ImportProblem("The library's list of songs couldn't be read.")
        }
        struct Version: Decodable { let formatVersion: Int }
        if let version = try? JSONDecoder().decode(Version.self, from: data), version.formatVersion != 1 {
            throw ImportProblem("This library was made by a newer exporter. Update Side Effects on this iPhone first.")
        }
        do {
            return try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            throw ImportProblem("The library's list of songs is damaged. Export it again on your Mac.")
        }
    }

    // MARK: Copying

    static func size(_ file: URL) -> Int64 {
        Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static func checkSpace(for bytes: Int64, from source: URL) throws {
        // Copies of files already on the iPhone in the app's own folder share their storage.
        if source.standardizedFileURL.path.hasPrefix(sharedFolder.standardizedFileURL.path) { return }
        let values = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 else { return }
        if bytes + 200_000_000 > free {
            let need = bytes.formatted(.byteCount(style: .file)), have = free.formatted(.byteCount(style: .file))
            throw ImportProblem("There isn't enough space. This music needs \(need) and this iPhone has \(have) free.")
        }
    }

    static func copy(_ song: Manifest.Song, from folder: URL, to storage: Storage) async throws -> ImportedSong {
        let type = (song.file as NSString).pathExtension.lowercased()
        // The id becomes a file name, so it must be exactly a SHA-256.
        guard song.id.wholeMatch(of: /[0-9a-f]{64}/) != nil, extensions.contains(type) else {
            throw ImportProblem("Its entry in the library is damaged.")
        }
        let source = folder.appending(path: "audio/\(song.id).\(type)")
        let (_, duration) = try bringIn(source, expecting: song.id, type: type, storage: storage)

        var track = Track(id: song.id, fileExtension: type, title: song.title)
        track.artists = song.artists
        track.albumArtists = song.albumArtists
        track.album = song.album
        track.genres = song.genres
        track.trackNumber = song.trackNumber
        track.discNumber = song.discNumber
        track.year = song.year
        track.duration = duration
        track.addedAt = song.addedAt.map(Date.init(timeIntervalSince1970:)) ?? .now
        track.lastPlayedAt = song.lastPlayedAt.map(Date.init(timeIntervalSince1970:))
        track.macPlays = song.playCount
        track.rating = song.rating
        track.loved = song.loved
        track.artwork = await artwork(for: song, in: folder, storage: storage)

        let embedded = await EmbeddedDetails.read(storage.audioFile(track))
        if track.artwork == nil { track.artwork = embedded.artwork.flatMap { saveArtwork($0, storage: storage) } }
        if song.needsReview { track.suggestDetails(fileName: song.title, embedded: embedded) }
        return ImportedSong(track: track, originalName: song.title, needsReview: song.needsReview)
    }

    static func copy(_ file: URL, to storage: Storage) async throws -> ImportedSong {
        let type = file.pathExtension.lowercased()
        guard extensions.contains(type) else {
            throw ImportProblem(type.isEmpty ? "It isn't an audio file." : "\(type.uppercased()) files aren't supported.")
        }
        let (id, duration) = try bringIn(file, expecting: nil, type: type, storage: storage)
        var track = Track(id: id, fileExtension: type, title: "")
        track.duration = duration
        let embedded = await EmbeddedDetails.read(storage.audioFile(track))
        let name = file.deletingPathExtension().lastPathComponent
        track.suggestDetails(fileName: name, embedded: embedded)
        track.artwork = embedded.artwork.flatMap { saveArtwork($0, storage: storage) }
        let complete = !embedded.title.isEmpty && !embedded.artist.isEmpty
        return ImportedSong(track: track, originalName: name, needsReview: !complete)
    }

    /// Copies to a temporary place, checks the copy, and only then moves it into the library.
    private static func bringIn(_ source: URL, expecting id: String?, type: String, storage: Storage) throws -> (String, Double) {
        if let id {
            let existing = storage.audio.appending(path: "\(id).\(type)")
            if let duration = try? playableDuration(existing) { return (id, duration) }
        }
        let staged = storage.staging.appending(path: "\(UUID().uuidString).\(type)")
        defer { try? FileManager.default.removeItem(at: staged) }
        do {
            try coordinated(source) { try FileManager.default.copyItem(at: $0, to: staged) }
        } catch CocoaError.fileWriteOutOfSpace {
            throw ImportProblem("This iPhone ran out of space.")
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            throw ImportProblem("The audio file is missing.")
        } catch {
            throw ImportProblem("It couldn't be copied. If it is in iCloud, download it in Files first.")
        }
        let actual = try hash(staged)
        if let id, id != actual { throw ImportProblem("The file is damaged. Export it again on your Mac.") }
        let duration = try playableDuration(staged)
        let destination = storage.audio.appending(path: "\(actual).\(type)")
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.moveItem(at: staged, to: destination)
        }
        return (actual, duration)
    }

    private static func playableDuration(_ file: URL) throws -> Double {
        guard let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { throw ImportProblem(damaged) }
        return Double(audio.length) / audio.processingFormat.sampleRate
    }

    static func hash(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 1 << 20) }), !chunk.isEmpty {
            try Task.checkCancellation()
            sha.update(data: chunk)
        }
        return hex(sha.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Lets iCloud Drive and other file providers download the file first.
    private static func coordinated<T>(_ url: URL, _ read: (URL) throws -> T) throws -> T {
        var problem: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &problem) { ready in
            result = Result { try read(ready) }
        }
        if let problem { throw problem }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    // MARK: Artwork

    static func artwork(for song: Manifest.Song, in folder: URL, storage: Storage) async -> String? {
        guard song.artwork != nil, song.id.wholeMatch(of: /[0-9a-f]{64}/) != nil else { return nil }
        let file = folder.appending(path: "artwork/\(song.id).jpg")
        guard let data = try? coordinated(file, { try Data(contentsOf: $0) }) else { return nil }
        return saveArtwork(data, storage: storage)
    }

    /// Stores one reduced copy per picture, however many songs share it.
    static func saveArtwork(_ data: Data, storage: Storage) -> String? {
        let id = hex(SHA256.hash(data: data))
        let file = storage.artworkFile(id)
        if FileManager.default.fileExists(atPath: file.path) { return id }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(output) ? id : nil
    }
}

/// Details stored inside an audio file.
struct EmbeddedDetails {
    var title = ""
    var artist = ""
    var album = ""
    var genre = ""
    var trackNumber: Int?
    var artwork: Data?

    static func read(_ file: URL) async -> EmbeddedDetails {
        var details = EmbeddedDetails()
        let asset = AVURLAsset(url: file)
        guard let items = try? await asset.load(.metadata) else { return details }
        func text(_ item: AVMetadataItem) async -> String? {
            guard let value = try? await item.load(.stringValue) else { return nil }
            return value.trimmed
        }
        for item in items {
            switch item.commonKey {
            case .commonKeyTitle where details.title.isEmpty: details.title = await text(item) ?? ""
            case .commonKeyArtist where details.artist.isEmpty: details.artist = await text(item) ?? ""
            case .commonKeyAlbumName where details.album.isEmpty: details.album = await text(item) ?? ""
            case .commonKeyArtwork where details.artwork == nil: details.artwork = try? await item.load(.dataValue)
            default:
                switch item.identifier {
                case .id3MetadataTrackNumber:
                    // Written as "3" or "3/12".
                    details.trackNumber = await text(item)?.split(separator: "/").first.flatMap { Int($0) }
                case .iTunesMetadataTrackNumber:
                    if let data = try? await item.load(.dataValue), data.count >= 4 {
                        let bytes = [UInt8](data)
                        details.trackNumber = Int(bytes[2]) << 8 | Int(bytes[3])
                    }
                case .id3MetadataContentType, .iTunesMetadataUserGenre:
                    // Old files hold a number such as "(17)", which means nothing to a reader.
                    if let genre = await text(item), genre.contains(where: \.isLetter) { details.genre = genre }
                default: break
                }
            }
        }
        return details
    }
}

extension Track {
    mutating func suggestDetails(fileName: String, embedded: EmbeddedDetails) {
        let guess = guessDetails(fromFileName: fileName)
        title = embedded.title.isEmpty ? guess.title : embedded.title
        let artist = !embedded.artist.isEmpty ? embedded.artist : embedded.title.isEmpty ? guess.artist : ""
        artists = artist.isEmpty ? [] : [artist]
        if album.isEmpty { album = embedded.album }
        if genres.isEmpty, !embedded.genre.isEmpty { genres = [embedded.genre] }
        trackNumber = trackNumber ?? embedded.trackNumber
    }
}

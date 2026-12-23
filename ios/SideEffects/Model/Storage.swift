import Foundation

/// Where everything lives on the iPhone.
struct Storage: Sendable {
    let root: URL
    var audio: URL { root.appending(path: "Audio", directoryHint: .isDirectory) }
    var artwork: URL { root.appending(path: "Artwork", directoryHint: .isDirectory) }
    /// Files still being copied. Emptied at every launch.
    var staging: URL { root.appending(path: "Staging", directoryHint: .isDirectory) }
    var library: URL { root.appending(path: "library.json") }
    var session: URL { root.appending(path: "session.json") }

    static let standard = Storage(root: .applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory))

    func prepare() throws {
        let files = FileManager.default
        try? files.removeItem(at: staging)
        for folder in [root, audio, artwork, staging] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // The music can always be imported again, so it doesn't take up iCloud backup space.
        for var folder in [audio, staging] {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
    }

    func audioFile(_ track: Track) -> URL { audio.appending(path: track.fileName) }
    func artworkFile(_ id: String) -> URL { artwork.appending(path: "\(id).jpg") }
}

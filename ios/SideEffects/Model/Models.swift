import Foundation

struct Track: Codable, Identifiable, Hashable {
    /// SHA-256 of the audio file, so the same song is never stored twice.
    let id: String
    var fileExtension: String
    var title: String
    var artists: [String] = []
    var albumArtists: [String] = []
    var album = ""
    var genres: [String] = []
    var trackNumber: Int?
    var discNumber: Int?
    var year: Int?
    var duration: Double = 0
    var addedAt = Date.now
    var lastPlayedAt: Date?
    var artwork: String?
    var loved = false
    var rating: Double?
    /// Plays recorded on the Mac and on this iPhone are kept apart, so importing again never loses either.
    var macPlays = 0
    var phonePlays = 0
    /// Set once the heart is changed on the iPhone. The iPhone's choice then wins over the Mac's.
    var lovedOnPhone = false

    var artist: String { artists.joined(separator: ", ") }
    var displayArtist: String { artists.isEmpty ? "Unknown Artist" : artist }
    var albumArtist: String { albumArtists.isEmpty ? displayArtist : albumArtists.joined(separator: ", ") }
    var plays: Int { macPlays + phonePlays }
    var fileName: String { "\(id).\(fileExtension)" }
}

struct Playlist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var tracks: [String] = []
    /// A Mac playlist edited on the iPhone is left alone by later imports.
    var editedOnPhone = false
}

/// A copied song that needs a title or artist before it joins the library.
struct ReviewItem: Codable, Identifiable, Hashable {
    var track: Track
    var originalName: String
    var id: String { track.id }
}

struct Album: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let year: Int?
    let artwork: String?
    let tracks: [String]
}

/// Everything saved between launches, apart from the audio and the play queue.
struct LibraryData: Codable {
    var version = 1
    var tracks: [Track] = []
    var playlists: [Playlist] = []
    var review: [ReviewItem] = []
}

/// The file written by `tools/export_library.py`.
struct Manifest: Decodable {
    struct Song: Decodable {
        let id: String
        let file: String
        let artwork: String?
        let title: String
        let artists: [String]
        let albumArtists: [String]
        let album: String
        let genres: [String]
        let trackNumber: Int?
        let discNumber: Int?
        let year: Int?
        let duration: Double
        let size: Int64
        let addedAt: Double?
        let lastPlayedAt: Double?
        let playCount: Int
        let rating: Double?
        let loved: Bool
    }

    struct List: Decodable {
        let id: String
        let name: String
        let tracks: [String]
    }

    let formatVersion: Int
    let tracks: [Song]
    let playlists: [List]
}

extension String {
    /// Lowercased, without accents or a leading "The", for sorting and searching.
    var sortKey: String {
        let folded = searchKey
        return folded.hasPrefix("the ") ? String(folded.dropFirst(4)) : folded
    }

    var searchKey: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

func formatTime(_ seconds: Double) -> String {
    let total = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

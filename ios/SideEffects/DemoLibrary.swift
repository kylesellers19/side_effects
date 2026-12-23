#if DEBUG
import AVFoundation
import UIKit

/// Made-up songs with generated tones, for tests and screenshots. Not part of a release build.
///
/// Launch arguments: `-reset` empties the app first, `-demo` imports the made-up library.
@MainActor
enum DemoLibrary {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static func resetIfAsked() {
        guard arguments.contains("-reset") else { return }
        try? FileManager.default.removeItem(at: Storage.standard.root)
        UserDefaults.standard.removeObject(forKey: "songSort")
    }

    static func seedIfAsked(importer: Importer) async {
        guard arguments.contains("-demo") else { return }
        do {
            let folder = try make()
            importer.start([folder])
            await importer.finish()
            let loose = folder.appending(path: "loose", directoryHint: .isDirectory)
            importer.start([loose])
            await importer.finish()
        } catch {
            log.error("Demo library failed: \(error)")
        }
    }

    private static let albums: [(title: String, artist: String, year: Int, genre: String, songs: [String])] = [
        ("Paper Lanterns", "The Quiet Harbor", 2021, "Indie", ["Low Tide", "Harbor Lights", "Every Window", "Salt and Rope"]),
        ("Night Bus", "Mara Ellison", 2023, "Electronic", ["Last Stop", "Neon Rain", "Seat Forty"]),
        ("Kitchen Tapes", "Juno & the Radiators", 2019, "Rock", ["Burnt Toast", "Kettle Song", "A Very Long Song Title That Keeps Going Past the Edge of the Screen"]),
        ("Élan", "Séraphine Duval", 2020, "Jazz", ["Après l'orage", "Quai Nord"]),
    ]

    static func make() throws -> URL {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "Side Effects Library", directoryHint: .isDirectory)
        try? files.removeItem(at: folder)
        for name in ["audio", "artwork", "loose"] {
            try files.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        var songs: [[String: Any]] = []
        var pitch = 220.0
        for (albumIndex, album) in albums.enumerated() {
            for (index, title) in album.songs.enumerated() {
                pitch *= 1.0595
                let tone = folder.appending(path: "tone.wav")
                try writeTone(to: tone, pitch: pitch, seconds: 150)
                let id = try ImportFiles.hash(tone)
                try files.moveItem(at: tone, to: folder.appending(path: "audio/\(id).wav"))
                // One album has no artwork, as real libraries often do.
                let hasArtwork = albumIndex != 2
                if hasArtwork { try cover(albumIndex).write(to: folder.appending(path: "artwork/\(id).jpg")) }
                songs.append([
                    "id": id, "file": "audio/\(id).wav", "artwork": hasArtwork ? "artwork/\(id).jpg" : NSNull(),
                    "title": title, "artists": [album.artist], "albumArtists": [album.artist], "album": album.title,
                    "genres": [album.genre], "trackNumber": index + 1, "discNumber": 1, "year": album.year,
                    "duration": 150, "size": 1_000_000, "addedAt": 1_700_000_000 + songs.count * 86_400,
                    "lastPlayedAt": NSNull(), "playCount": index, "rating": NSNull(), "loved": index == 0,
                ])
            }
        }
        let ids = songs.compactMap { $0["id"] as? String }
        let manifest: [String: Any] = [
            "formatVersion": 1, "exportedAt": "2026-01-01T00:00:00Z", "tracks": songs,
            "playlists": [["id": "1", "name": "Sunday Morning", "tracks": [ids[1], ids[4], ids[10]]]],
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appending(path: "manifest.json"))

        try writeTone(to: folder.appending(path: "loose/Demo Artist - First Take Produced by Someone.wav"), pitch: 150, seconds: 5)
        try writeTone(to: folder.appending(path: "loose/voice memo 7.wav"), pitch: 160, seconds: 5)
        try Data("not audio".utf8).write(to: folder.appending(path: "loose/Broken File.mp3"))
        return folder
    }

    nonisolated static func writeTone(to file: URL, pitch: Double, seconds: Double, channels: AVAudioChannelCount = 1) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 22_050, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ]
        let audio = try AVAudioFile(forWriting: file, settings: settings)
        // One short stretch is written over and over, which keeps long tones quick to make.
        let length = min(seconds, 1)
        let frames = AVAudioFrameCount(length * 22_050)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: frames), let data = buffer.floatChannelData else { return }
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(frames) { data[channel][frame] = Float(sin(Double(frame) / 22_050 * pitch * 2 * .pi) * 0.1) }
        }
        for _ in 0..<Int((seconds / length).rounded()) { try audio.write(from: buffer) }
    }

    private static func cover(_ index: Int) -> Data {
        let colors: [(UIColor, UIColor)] = [(.systemTeal, .systemIndigo), (.systemPurple, .black), (.systemGray, .systemBrown), (.systemYellow, .systemPink)]
        let size = CGSize(width: 800, height: 800)
        return UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { context in
            let (first, second) = colors[index % colors.count]
            first.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            second.setFill()
            for ring in 0..<4 {
                let inset = Double(ring) * 90 + 60
                let circle = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                context.cgContext.setAlpha(0.35)
                context.cgContext.fillEllipse(in: circle.offsetBy(dx: Double(ring * 40), dy: Double(index * 20)))
            }
        }
    }
}
#endif

import AVFoundation
import Foundation
import Testing
@testable import SideEffects

/// These play real, quiet tones, so they also check the audio engine.
@MainActor @Suite(.serialized)
final class PlayerTests {
    private let store: LibraryStore
    private let folder: URL
    private var player: Player!

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        store = LibraryStore(storage: Storage(root: folder))
        // Mono and stereo tones need different engine connections.
        let tones: [(String, Double, AVAudioChannelCount)] = [("a", 2, 1), ("b", 2, 1), ("c", 2, 2), ("long", 30, 1)]
        for (id, seconds, channels) in tones {
            var track = Track(id: id, fileExtension: "wav", title: id)
            track.artists = ["Tone"]
            track.duration = seconds
            try DemoLibrary.writeTone(to: store.storage.audioFile(track), pitch: 220, seconds: seconds, channels: channels)
            store.add([ImportedSong(track: track, originalName: id, needsReview: false)])
        }
        player = Player(store: store)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func wait(_ seconds: Double = 10, until condition: () -> Bool) async throws -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @Test func playsThroughAListAndCountsPlays() async throws {
        player.play(["a", "b", "c"], from: "Test")
        try #require(player.isPlaying, "Sound didn't start: \(player.message ?? "")")
        let start = Date.now
        #expect(try await wait { self.player.current?.id == "b" })
        #expect(try await wait { self.player.current?.id == "c" })
        #expect(try await wait { !self.player.isPlaying })
        let elapsed = Date.now.timeIntervalSince(start)
        print("Three 2-second tones took \(elapsed) seconds")
        #expect(elapsed > 5 && elapsed < 9)
        #expect(["a", "b", "c"].map { store.tracks[$0]!.phonePlays } == [1, 1, 1])
        #expect(player.position == 0)
    }

    @Test func pauseSeekAndRestore() async throws {
        player.play(["long", "a"], from: "Test")
        #expect(try await wait { self.player.position > 0.4 })
        player.seek(to: 20)
        #expect(player.isPlaying)
        #expect(try await wait { self.player.position > 20.4 })
        player.pause()
        let stopped = player.position
        try await Task.sleep(for: .seconds(1))
        #expect(player.position == stopped)

        let restored = Player(store: store)
        #expect(restored.current?.id == "long")
        #expect(!restored.isPlaying)
        #expect(abs(restored.position - stopped) < 0.1)
        #expect(restored.queue.rest.map(\.track) == ["a"])
        restored.resume()
        #expect(try await wait { restored.position > stopped + 0.3 })
        restored.pause()
    }

    @Test func reopensOnASongThatJustStarted() {
        player.play(["a", "b", "c"], from: "Test")
        player.next()
        #expect(Player(store: store).current?.id == "b")
        player.pause()
    }

    @Test func changingWhatFollowsLate() async throws {
        player.play(["a", "b"], from: "Test")
        // By now "b" has been handed to the engine.
        #expect(try await wait { self.player.position > 0.9 })
        player.playNext(["c"])
        #expect(try await wait { self.player.current?.id != "a" })
        #expect(player.current?.id == "c")
        player.pause()
    }

    @Test func skipsAMissingFile() async throws {
        try FileManager.default.removeItem(at: store.storage.audioFile(store.tracks["b"]!))
        player.play(["b", "long"], from: "Test")
        #expect(player.current?.id == "long")
        #expect(player.message?.contains("couldn't be played") == true)
        player.pause()
    }

    @Test func removingTheCurrentSongMovesOn() async throws {
        player.play(["a", "long"], from: "Test")
        player.forget(["a"])
        store.remove(["a"])
        #expect(player.current?.id == "long")
        #expect(player.isPlaying)
        player.forget(["long"])
        #expect(player.current == nil)
        #expect(!player.isPlaying)
    }

    @Test func queueingWithNothingLoaded() {
        player.addToQueue(["a", "b"])
        #expect(player.current?.id == "a")
        #expect(!player.isPlaying)
        #expect(player.queue.queued.map(\.track) == ["b"])
    }
}

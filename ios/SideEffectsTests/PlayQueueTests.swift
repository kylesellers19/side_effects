import Foundation
import Testing
@testable import SideEffects

struct PlayQueueTests {
    private func queue(_ tracks: [String] = ["a", "b", "c", "d"], at index: Int = 0) -> PlayQueue {
        var queue = PlayQueue()
        queue.play(tracks, at: index, from: "Test")
        return queue
    }

    private func upcoming(_ queue: PlayQueue) -> [String] { (queue.queued + queue.rest).map(\.track) }

    @Test func playsTheRestOfTheListInOrder() {
        var queue = queue(at: 1)
        #expect(queue.current?.track == "b")
        #expect(upcoming(queue) == ["c", "d"])
        #expect(queue.advance() == "c")
        #expect(queue.advance() == "d")
        #expect(queue.advance() == nil)
        #expect(queue.current?.track == "d")
    }

    @Test func queuedSongsPlayBeforeTheList() {
        var queue = queue()
        queue.addToQueue(["x"])
        queue.addToQueue(["y"])
        queue.playNext(["z"])
        #expect(upcoming(queue) == ["z", "x", "y", "b", "c", "d"])
        #expect(queue.advance(automatic: true) == "z")
        #expect(upcoming(queue) == ["x", "y", "b", "c", "d"])
    }

    @Test func whatIsShownIsWhatPlays() {
        for shuffle in [false, true] {
            var queue = PlayQueue()
            queue.play((0..<50).map(String.init), at: 7, from: "Test", shuffle: shuffle)
            queue.playNext(["x", "y"])
            let shown = upcoming(queue)
            var played: [String] = []
            while true {
                let expected = queue.following()
                let next = queue.advance(automatic: true)
                #expect(expected == next)
                guard let next else { break }
                played.append(next)
            }
            #expect(played == shown)
        }
    }

    @Test func shuffleKeepsEverySongAndTurnsOffAgain() {
        let tracks = (0..<40).map(String.init)
        var queue = queue(tracks, at: 10)
        queue.setShuffled(true)
        #expect(queue.current?.track == "10")
        #expect(Set(upcoming(queue)) == Set(tracks[11...]))
        queue.setShuffled(false)
        #expect(upcoming(queue) == Array(tracks[11...]))

        queue.play(tracks, at: 10, from: "Test", shuffle: true)
        #expect(Set(upcoming(queue)) == Set(tracks).subtracting(["10"]))
    }

    @Test func turningShuffleOffDuringAQueuedSongContinuesTheList() {
        var queue = queue()
        queue.addToQueue(["x"])
        queue.advance()
        queue.setShuffled(true)
        queue.setShuffled(false)
        #expect(queue.current?.track == "x")
        #expect(upcoming(queue) == ["b", "c", "d"])
    }

    @Test func repeatAllStartsOver() {
        var queue = queue(["a", "b"], at: 1)
        queue.repeatMode = .all
        #expect(queue.following() == "a")
        #expect(queue.advance(automatic: true) == "a")
        #expect(upcoming(queue) == ["b"])
    }

    @Test func repeatAllWithOneSong() {
        var queue = queue(["a"])
        queue.repeatMode = .all
        #expect(queue.advance(automatic: true) == "a")
        #expect(queue.advance(automatic: true) == "a")
    }

    @Test func repeatOneOnlyHoldsWhenTheSongEndsByItself() {
        var queue = queue()
        queue.repeatMode = .one
        #expect(queue.following() == "a")
        #expect(queue.advance(automatic: true) == "a")
        #expect(queue.advance() == "b")
    }

    @Test func goingBackAndForwardAgain() {
        var queue = queue()
        queue.advance()
        #expect(queue.goBack() == "a")
        #expect(upcoming(queue) == ["b", "c", "d"])
        #expect(queue.goBack() == nil)
    }

    @Test func reorderAndRemove() {
        var queue = queue()
        queue.moveRest(from: [2], to: 0)
        #expect(upcoming(queue) == ["d", "b", "c"])
        queue.moveRest(from: [0], to: 3)
        #expect(upcoming(queue) == ["b", "c", "d"])
        queue.removeUpcoming([queue.rest[1].id])
        #expect(upcoming(queue) == ["b", "d"])
    }

    @Test func removingOneOfTwoIdenticalSongsKeepsTheOther() {
        var queue = queue(["a", "b", "b"])
        queue.removeUpcoming([queue.rest[0].id])
        #expect(upcoming(queue) == ["b"])
    }

    @Test func jumpingKeepsQueuedSongs() {
        var queue = queue()
        queue.addToQueue(["x"])
        #expect(queue.jump(to: queue.rest[1].id) == "c")
        #expect(upcoming(queue) == ["x", "d"])
        #expect(queue.goBack() == "b")
    }

    @Test func forgettingTheCurrentSong() {
        var queue = queue()
        let lostCurrent = queue.forget(["a", "c"])
        #expect(lostCurrent)
        #expect(queue.current == nil)
        #expect(queue.advance() == "b")
        #expect(upcoming(queue) == ["d"])
        let lostAgain = queue.forget(["d"])
        #expect(!lostAgain)
        #expect(queue.advance() == nil)
    }

    @Test func survivesSaving() throws {
        var queue = queue()
        queue.addToQueue(["x"])
        queue.repeatMode = .all
        #expect(try JSONDecoder().decode(PlayQueue.self, from: JSONEncoder().encode(queue)) == queue)
    }
}

struct PlayCounterTests {
    private func listen(_ counter: inout PlayCounter, from start: Double, to end: Double, of duration: Double) -> Int {
        stride(from: start, through: end, by: 0.5).filter { counter.update(position: $0, duration: duration) }.count
    }

    @Test func countsOnceAfterHalf() {
        var counter = PlayCounter()
        #expect(listen(&counter, from: 0, to: 49.5, of: 100) == 0)
        #expect(listen(&counter, from: 50, to: 100, of: 100) == 1)
    }

    @Test func countsLongSongsAfterFourMinutes() {
        var counter = PlayCounter()
        #expect(listen(&counter, from: 0, to: 239.5, of: 3600) == 0)
        #expect(listen(&counter, from: 240, to: 300, of: 3600) == 1)
    }

    @Test func skippingAheadIsNotListening() {
        var counter = PlayCounter()
        #expect(listen(&counter, from: 0, to: 10, of: 100) == 0)
        #expect(listen(&counter, from: 80, to: 100, of: 100) == 0)
    }
}

struct NameGuessTests {
    @Test(arguments: [
        ("LGP QUA - Ruthless ft. Zah Sosaa Produced by Jahlil beats", "Ruthless ft. Zah Sosaa", "LGP QUA"),
        ("Artist - Song (Prod. by Someone)", "Song", "Artist"),
        ("Artist - Song - Live", "Song - Live", "Artist"),
        ("01 - Song", "Song", ""),
        ("Just_a_Name", "Just a Name", ""),
        ("Self-Titled", "Self-Titled", ""),
        ("Produced by Someone", "Produced by Someone", ""),
        (" - Song", "- Song", ""),
    ])
    func guesses(name: String, title: String, artist: String) {
        let guess = guessDetails(fromFileName: name)
        #expect(guess.title == title)
        #expect(guess.artist == artist)
    }
}

import Foundation

enum RepeatMode: String, Codable, CaseIterable {
    case off, all, one
}

/// Decides what plays and in which order. It knows nothing about audio.
struct PlayQueue: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        let id: Int
        let track: String
    }

    private(set) var current: Entry?
    /// Songs queued by hand. They play before the rest of the list.
    private(set) var queued: [Entry] = []
    /// What is left of the album, playlist or list being played.
    private(set) var rest: [Entry] = []
    private(set) var history: [Entry] = []
    private(set) var sourceName = ""
    private(set) var shuffled = false
    var repeatMode = RepeatMode.off
    /// The whole list in its original order.
    private var source: [Entry] = []
    private var lastID = 0

    private mutating func entry(_ track: String) -> Entry {
        lastID += 1
        return Entry(id: lastID, track: track)
    }

    mutating func play(_ tracks: [String], at index: Int, from name: String, shuffle: Bool? = nil) {
        guard tracks.indices.contains(index) else { return }
        if let shuffle { shuffled = shuffle }
        source = tracks.map { entry($0) }
        sourceName = name
        history = []
        current = source[index]
        rest = shuffled ? source.filter { $0.id != current?.id }.shuffled() : Array(source[(index + 1)...])
    }

    /// Moves to the next song. `automatic` is true when a song ended by itself.
    @discardableResult
    mutating func advance(automatic: Bool = false) -> String? {
        if automatic, repeatMode == .one, let current { return current.track }
        if queued.isEmpty, rest.isEmpty, repeatMode == .all { refill() }
        guard !queued.isEmpty || !rest.isEmpty else { return nil }
        if let current { history.append(current) }
        if history.count > 500 { history.removeFirst(history.count - 500) }
        current = queued.isEmpty ? rest.removeFirst() : queued.removeFirst()
        return current?.track
    }

    /// The song that follows when the current one ends, without moving to it.
    func following() -> String? {
        var copy = self
        // A shuffled list is drawn again when it repeats, so what follows its last song isn't known yet.
        if queued.isEmpty, rest.isEmpty, repeatMode == .all, shuffled { return nil }
        return copy.advance(automatic: true)
    }

    mutating func goBack() -> String? {
        guard let previous = history.popLast() else { return nil }
        if let current { rest.insert(current, at: 0) }
        current = previous
        return previous.track
    }

    private mutating func refill() {
        rest = source.map { entry($0.track) }
        source = rest
        if shuffled {
            rest.shuffle()
            // Don't open the new round with the song that just ended.
            if rest.count > 1, rest[0].track == current?.track { rest.swapAt(0, rest.count - 1) }
        }
    }

    mutating func setShuffled(_ on: Bool) {
        guard on != shuffled else { return }
        shuffled = on
        if on {
            rest.shuffle()
            return
        }
        // Back to list order, continuing after the current song.
        let positions = Dictionary(uniqueKeysWithValues: source.enumerated().map { ($1.id, $0) })
        let anchor = (history + [current].compactMap(\.self)).last { positions[$0.id] != nil }.flatMap { positions[$0.id] }
        rest = Array(source[((anchor ?? -1) + 1)...])
    }

    mutating func playNext(_ tracks: [String]) {
        queued.insert(contentsOf: tracks.map { entry($0) }, at: 0)
    }

    mutating func addToQueue(_ tracks: [String]) {
        queued.append(contentsOf: tracks.map { entry($0) })
    }

    /// Plays an upcoming entry now. Songs skipped over in the list are left behind, queued songs are kept.
    mutating func jump(to id: Int) -> String? {
        if let index = queued.firstIndex(where: { $0.id == id }) {
            if let current { history.append(current) }
            current = queued.remove(at: index)
        } else if let index = rest.firstIndex(where: { $0.id == id }) {
            if let current { history.append(current) }
            history.append(contentsOf: rest[..<index])
            current = rest[index]
            rest.removeFirst(index + 1)
        }
        return current?.track
    }

    mutating func removeUpcoming(_ ids: Set<Int>) {
        queued.removeAll { ids.contains($0.id) }
        rest.removeAll { ids.contains($0.id) }
        source.removeAll { ids.contains($0.id) }
    }

    mutating func moveQueued(from offsets: IndexSet, to destination: Int) {
        queued.move(from: offsets, to: destination)
    }

    mutating func moveRest(from offsets: IndexSet, to destination: Int) {
        rest.move(from: offsets, to: destination)
    }

    mutating func clearQueued() {
        queued = []
    }

    /// Forgets songs that left the library. Returns true if the current song was one of them.
    mutating func forget(_ tracks: Set<String>) -> Bool {
        queued.removeAll { tracks.contains($0.track) }
        rest.removeAll { tracks.contains($0.track) }
        source.removeAll { tracks.contains($0.track) }
        history.removeAll { tracks.contains($0.track) }
        guard let current, tracks.contains(current.track) else { return false }
        self.current = nil
        return true
    }
}

extension Array {
    /// Same meaning as SwiftUI's `onMove`, without importing SwiftUI here.
    mutating func move(from offsets: IndexSet, to destination: Int) {
        let moved = offsets.compactMap { indices.contains($0) ? self[$0] : nil }
        let before = offsets.filter { $0 < destination }.count
        for index in offsets.reversed() where indices.contains(index) { remove(at: index) }
        insert(contentsOf: moved, at: Swift.min(Swift.max(destination - before, 0), count))
    }
}

/// Counts a play after half the song or four minutes of listening, whichever comes first.
struct PlayCounter {
    private(set) var listened = 0.0
    private(set) var counted = false
    private var lastPosition: Double?

    /// Feed the playback position. Returns true once, when the song counts as played.
    mutating func update(position: Double, duration: Double) -> Bool {
        defer { lastPosition = position }
        // Jumps are seeks, not listening.
        if let lastPosition, position > lastPosition, position - lastPosition < 3 { listened += position - lastPosition }
        guard !counted, duration > 0, listened >= min(duration / 2, 240) else { return false }
        counted = true
        return true
    }
}

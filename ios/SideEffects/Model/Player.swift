import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// Plays the queue and keeps the Lock Screen, headphones and interruptions in step with it.
@MainActor @Observable
final class Player {
    private(set) var queue = PlayQueue()
    private(set) var isPlaying = false
    private(set) var position = 0.0
    private(set) var duration = 0.0
    /// Something the user should know, such as a song that couldn't be played.
    var message: String?

    var current: Track? { queue.current.flatMap { store.tracks[$0.track] } }
    var hasNext: Bool { !queue.queued.isEmpty || !queue.rest.isEmpty || queue.repeatMode == .all }

    /// One song handed to the audio engine.
    private struct Segment {
        let track: String
        let format: AVAudioFormat
        /// Where in the song this segment begins.
        let start: Double
        let frames: AVAudioFramePosition
        let duration: Double
    }

    private struct Session: Codable {
        var queue: PlayQueue
        var position: Double
    }

    private let store: LibraryStore
    @ObservationIgnored private var engine = AVAudioEngine()
    @ObservationIgnored private var node = AVAudioPlayerNode()
    @ObservationIgnored private var connectedFormat: AVAudioFormat?
    @ObservationIgnored private var playing: Segment?
    /// The following song, already handed over so that there is no gap.
    @ObservationIgnored private var prepared: Segment?
    /// Frames played by earlier segments since the node last started.
    @ObservationIgnored private var framesBefore: AVAudioFramePosition = 0
    /// Changes whenever scheduled audio is thrown away, so that late callbacks are ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var counter = PlayCounter()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var lastSessionSave = Date.distantPast

    init(store: LibraryStore) {
        self.store = store
        engine.attach(node)
        restoreSession()
        observeSystem()
        addRemoteCommands()
        updateNowPlaying()
    }

    // MARK: Starting songs

    func play(_ tracks: [String], at index: Int = 0, from name: String, shuffle: Bool? = nil) {
        queue.play(tracks, at: index, from: name, shuffle: shuffle)
        startCurrent()
    }

    func shuffle(_ tracks: [String], from name: String) {
        guard let index = tracks.indices.randomElement() else { return }
        play(tracks, at: index, from: name, shuffle: true)
    }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        interrupted = false
        guard let track = queue.current?.track else { return }
        if playing == nil, !load(track, at: position) { return }
        guard startEngine() else { return }
        node.play()
        isPlaying = true
        startTimer()
        updateNowPlaying()
        // Saved right away, so that closing the app just after a change reopens on this song.
        saveSession()
    }

    func pause() {
        guard isPlaying else { return }
        updatePosition()
        node.pause()
        engine.pause()
        isPlaying = false
        stopTimer()
        updateNowPlaying()
        saveSession()
    }

    func next() {
        guard queue.advance() != nil else { return }
        startCurrent()
    }

    func previous() {
        updatePosition()
        if position > 3 || queue.history.isEmpty {
            seek(to: 0)
        } else if queue.goBack() != nil {
            startCurrent()
        }
    }

    func seek(to seconds: Double) {
        guard let track = queue.current?.track else { return }
        let target = min(max(0, seconds), max(0, duration - 0.1))
        let resumeAfter = isPlaying
        // Listening time already counted stays counted.
        let kept = counter
        if load(track, at: target), resumeAfter { resume() }
        counter = kept
        updateNowPlaying()
        saveSession()
    }

    /// Plays the queue's current song, moving past any that can't be opened.
    private func startCurrent() {
        for _ in 0..<20 {
            guard let track = queue.current?.track else { break }
            if load(track, at: 0) { return resume() }
            guard queue.advance() != nil else { break }
        }
        stopAtEnd()
    }

    private func stopAtEnd() {
        unload()
        position = 0
        isPlaying = false
        stopTimer()
        updateNowPlaying()
        saveSession()
    }

    // MARK: The audio engine

    private func unload() {
        generation += 1
        node.stop()
        playing = nil
        prepared = nil
        framesBefore = 0
    }

    private func load(_ id: String, at seconds: Double) -> Bool {
        unload()
        counter = PlayCounter()
        position = seconds
        guard let track = store.tracks[id], let file = try? AVAudioFile(forReading: store.storage.audioFile(track)) else {
            message = "“\(store.tracks[id]?.title ?? "This song")” couldn't be played. Remove it and import it again."
            return false
        }
        if connectedFormat != file.processingFormat {
            engine.stop()
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
            connectedFormat = file.processingFormat
        }
        playing = schedule(file, track: id, from: seconds)
        duration = playing?.duration ?? 0
        return playing != nil
    }

    private func schedule(_ file: AVAudioFile, track: String, from seconds: Double) -> Segment? {
        let rate = file.processingFormat.sampleRate
        let start = min(AVAudioFramePosition(seconds * rate), max(0, file.length - 1))
        let frames = file.length - start
        guard frames > 0 else { return nil }
        let token = generation
        node.scheduleSegment(
            file, startingFrame: start, frameCount: AVAudioFrameCount(frames), at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor in self?.segmentEnded(token) }
        }
        return Segment(
            track: track, format: file.processingFormat, start: Double(start) / rate, frames: frames,
            duration: Double(file.length) / rate)
    }

    private func startEngine() -> Bool {
        guard !engine.isRunning else { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
            try engine.start()
            return true
        } catch {
            log.error("Audio could not start: \(error)")
            message = "Sound couldn't start. Another app may be using it, such as a phone call. Try again."
            isPlaying = false
            updateNowPlaying()
            return false
        }
    }

    private func segmentEnded(_ token: Int) {
        guard token == generation, let ended = playing else { return }
        // Catches the last moments since the timer's final update.
        count(at: ended.duration)
        guard let track = queue.advance(automatic: true) else { return stopAtEnd() }
        if let prepared, prepared.track == track {
            framesBefore += ended.frames
            playing = prepared
            self.prepared = nil
            counter = PlayCounter()
            duration = prepared.duration
            updatePosition()
            updateNowPlaying()
            saveSession()
        } else {
            startCurrent()
        }
    }

    /// Hands over the following song shortly before it is needed.
    private func prepareFollowing() {
        guard isPlaying, prepared == nil, duration - position < 8,
              let id = queue.following(), let track = store.tracks[id],
              let file = try? AVAudioFile(forReading: store.storage.audioFile(track)),
              file.processingFormat == connectedFormat
        else { return }
        prepared = schedule(file, track: id, from: 0)
    }

    /// Up Next may have changed after the following song was handed over.
    private func queueChanged() {
        if let prepared, prepared.track != queue.following() { seek(to: livePosition() ?? position) }
        updateNowPlaying()
        saveSession()
    }

    // MARK: Position

    private func livePosition() -> Double? {
        guard let playing, engine.isRunning, let time = node.lastRenderTime, time.isSampleTimeValid,
              let played = node.playerTime(forNodeTime: time)
        else { return nil }
        let rate = playing.format.sampleRate
        let before = Double(framesBefore) / rate
        return min(max(0, playing.start + Double(played.sampleTime) / played.sampleRate - before), playing.duration)
    }

    private func updatePosition() {
        if let live = livePosition() { position = live }
    }

    private func count(at position: Double) {
        guard let track = playing?.track, counter.update(position: position, duration: duration) else { return }
        store.countPlay(track)
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Common mode keeps the time moving while a list is being scrolled.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        updatePosition()
        count(at: position)
        prepareFollowing()
        if Date.now.timeIntervalSince(lastSessionSave) > 10 { saveSession() }
    }

    // MARK: Changing Up Next

    func playNext(_ tracks: [String]) { addingToQueue { queue.playNext(tracks) } }
    func addToQueue(_ tracks: [String]) { addingToQueue { queue.addToQueue(tracks) } }

    /// With nothing loaded, the first queued song becomes the current one, ready to play.
    private func addingToQueue(_ add: () -> Void) {
        add()
        if queue.current == nil, let track = queue.advance() { _ = load(track, at: 0) }
        queueChanged()
    }

    func jump(to entry: PlayQueue.Entry) {
        if queue.jump(to: entry.id) != nil { startCurrent() }
    }

    func removeUpcoming(_ ids: Set<Int>) {
        queue.removeUpcoming(ids)
        queueChanged()
    }

    func moveQueued(from offsets: IndexSet, to destination: Int) {
        queue.moveQueued(from: offsets, to: destination)
        queueChanged()
    }

    func moveRest(from offsets: IndexSet, to destination: Int) {
        queue.moveRest(from: offsets, to: destination)
        queueChanged()
    }

    func clearQueued() {
        queue.clearQueued()
        queueChanged()
    }

    func toggleShuffle() {
        queue.setShuffled(!queue.shuffled)
        queueChanged()
    }

    func cycleRepeat() {
        queue.repeatMode = switch queue.repeatMode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        queueChanged()
    }

    /// Call before songs are removed from the library.
    func forget(_ tracks: Set<String>) {
        let wasPlaying = isPlaying
        guard queue.forget(tracks) else { return queueChanged() }
        guard let next = queue.advance() else { return stopAtEnd() }
        if wasPlaying {
            startCurrent()
        } else {
            _ = load(next, at: 0)
            queueChanged()
        }
    }

    // MARK: Remembering where playback was

    func saveSession() {
        lastSessionSave = .now
        let session = Session(queue: queue, position: position)
        do {
            try JSONEncoder().encode(session).write(to: store.storage.session, options: .atomic)
        } catch {
            log.error("Playback position could not be saved: \(error)")
        }
    }

    private func restoreSession() {
        guard let data = try? Data(contentsOf: store.storage.session),
              let session = try? JSONDecoder().decode(Session.self, from: data)
        else { return }
        queue = session.queue
        guard let track = current else {
            if let missing = queue.current?.track { _ = queue.forget([missing]) }
            return
        }
        duration = track.duration
        position = min(session.position, duration)
    }

    // MARK: Phone calls, headphones and other changes

    private func observeSystem() {
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, _ action: @escaping @MainActor (Notification) -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { action(note) }
            }
        }
        observe(AVAudioSession.interruptionNotification) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            if AVAudioSession.InterruptionType(rawValue: raw) == .began {
                guard isPlaying else { return }
                pause()
                interrupted = true
            } else {
                let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                if interrupted, options.contains(.shouldResume) { resume() }
                interrupted = false
            }
        }
        observe(AVAudioSession.routeChangeNotification) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            if AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable { self?.pause() }
        }
        observe(.AVAudioEngineConfigurationChange) { [weak self] note in
            guard let self, note.object as? AVAudioEngine === engine else { return }
            rebuildAudio(resume: isPlaying)
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            guard let self else { return }
            engine = AVAudioEngine()
            node = AVAudioPlayerNode()
            engine.attach(node)
            rebuildAudio(resume: false)
        }
    }

    /// The engine stops and forgets its schedule when the output changes, for example to Bluetooth.
    private func rebuildAudio(resume shouldResume: Bool) {
        let kept = counter
        unload()
        connectedFormat = nil
        isPlaying = false
        stopTimer()
        if shouldResume { resume() }
        counter = kept
        updateNowPlaying()
    }

    // MARK: Lock Screen and Control Center

    private func addRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.addTarget { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        add(commands.playCommand) { $0.resume() }
        add(commands.pauseCommand) { $0.pause() }
        add(commands.togglePlayPauseCommand) { $0.toggle() }
        add(commands.nextTrackCommand) { $0.next() }
        add(commands.previousTrackCommand) { $0.previous() }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
    }

    private func updateNowPlaying() {
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = hasNext
        let center = MPNowPlayingInfoCenter.default()
        guard let track = current else {
            center.nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.displayArtist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let id = track.artwork, let image = UIImage(contentsOfFile: store.storage.artworkFile(id).path) {
            info[MPMediaItemPropertyArtwork] = Self.artwork(image)
        }
        center.nowPlayingInfo = info
    }

    /// The system asks for the picture on its own thread, so this must not belong to the main actor.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}

import AVKit
import SwiftUI

struct MiniPlayer: View {
    @Environment(Player.self) private var player
    @Environment(AppState.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let track = player.current {
            HStack(spacing: 4) {
                Button { app.showsNowPlaying = true } label: {
                    HStack(spacing: 12) {
                        ArtworkView(artwork: track.artwork, seed: track.album.isEmpty ? track.title : track.album, cornerRadius: 8)
                            .frame(width: 42)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title).font(.subheadline.weight(.semibold))
                            Text(track.displayArtist).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Now playing: \(track.title), \(track.displayArtist)")
                .accessibilityHint("Opens the player")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("miniPlayer")
                control(player.isPlaying ? "Pause" : "Play", player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
                control("Next", "forward.fill") { player.next() }.disabled(!player.hasNext)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.leading, 8)
            .padding(.vertical, 6)
            .background(alignment: .bottom) {
                GeometryReader { space in
                    Rectangle().fill(.accent)
                        .frame(width: space.size.width * min(1, player.position / max(1, player.duration)), height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .accessibilityHidden(true)
            }
            .background(.regularMaterial)
            .clipShape(.rect(cornerRadius: 14))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }

    private func control(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3).dynamicTypeSize(...DynamicTypeSize.xLarge).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct NowPlayingView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(AppState.self) private var app
    @State private var showsQueue = false

    var body: some View {
        GeometryReader { space in
            ScrollView {
                if let track = player.current { content(track, space.size) }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background { backdrop }
        .presentationDragIndicator(.visible)
        .overlay(alignment: .top) { NoticeView() }
        .sheet(isPresented: $showsQueue) { QueueView() }
        .songSheets(active: app.showsNowPlaying)
        .onChange(of: player.current == nil) { _, gone in if gone { app.showsNowPlaying = false } }
    }

    /// The artwork gives the screen its color.
    private var backdrop: some View {
        Color(.systemBackground)
            .overlay {
                GeometryReader { space in
                    if let track = player.current {
                        let side = max(space.size.width, space.size.height) * 1.2
                        ArtworkView(artwork: track.artwork, seed: track.album.isEmpty ? track.title : track.album, cornerRadius: 0, pixels: 100)
                            .frame(width: side, height: side)
                            .blur(radius: 70)
                            .opacity(0.3)
                            .position(x: space.size.width / 2, y: space.size.height / 2)
                    }
                }
            }
            .clipped()
            .ignoresSafeArea()
    }

    private func content(_ track: Track, _ size: CGSize) -> some View {
        VStack(spacing: 0) {
            Text(player.queue.sourceName.isEmpty ? "Now Playing" : player.queue.sourceName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, 44)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .leading) {
                    Button { app.showsNowPlaying = false } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close Player")
                    .offset(x: -12)
                }
                .padding(.top, 14)
            Spacer(minLength: 16)
            ArtworkView(artwork: track.artwork, seed: track.album.isEmpty ? track.title : track.album, cornerRadius: 16, pixels: 1200)
                .frame(width: max(120, min(size.width - 56, size.height * 0.44)))
                .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
            Spacer(minLength: 24)
            VStack(spacing: 20) {
                titleRow(track)
                Scrubber()
                transport
                extras
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .frame(minHeight: size.height)
        .frame(maxWidth: .infinity)
    }

    private func titleRow(_ track: Track) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.title2.bold()).lineLimit(2)
                Text(track.displayArtist).font(.title3).foregroundStyle(.secondary).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button { store.toggleLoved(track.id) } label: {
                Image(systemName: track.loved ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(track.loved ? Color.accentColor : .primary)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(track.loved ? "Remove Favorite" : "Favorite")
            .sensoryFeedback(.impact, trigger: track.loved)
            Menu { SongActions(id: track.id) } label: {
                Image(systemName: "ellipsis").font(.title2).foregroundStyle(.primary).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel("More")
        }
        .buttonStyle(.plain)
    }

    private var transport: some View {
        HStack {
            Spacer()
            button("Previous", "backward.fill", .title, 64) { player.previous() }
            Spacer()
            button(player.isPlaying ? "Pause" : "Play", player.isPlaying ? "pause.circle.fill" : "play.circle.fill", .system(size: 70), 76) { player.toggle() }
            Spacer()
            button("Next", "forward.fill", .title, 64) { player.next() }.disabled(!player.hasNext)
            Spacer()
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .buttonStyle(.plain)
    }

    private func button(_ label: String, _ symbol: String, _ font: Font, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(font).frame(width: size, height: size).contentShape(.rect)
        }
        .accessibilityLabel(label)
    }

    private var extras: some View {
        HStack {
            toggle("Shuffle", "shuffle", on: player.queue.shuffled, value: player.queue.shuffled ? "On" : "Off") { player.toggleShuffle() }
            Spacer()
            toggle(
                "Repeat", player.queue.repeatMode == .one ? "repeat.1" : "repeat", on: player.queue.repeatMode != .off,
                value: ["Off", "All", "One Song"][RepeatMode.allCases.firstIndex(of: player.queue.repeatMode) ?? 0]
            ) { player.cycleRepeat() }
            Spacer()
            RoutePicker().frame(width: 48, height: 48).accessibilityLabel("AirPlay")
            Spacer()
            toggle("Up Next", "list.bullet", on: false, value: "") { showsQueue = true }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .buttonStyle(.plain)
    }

    private func toggle(_ label: String, _ symbol: String, on: Bool, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(on ? Color.accentColor : .secondary)
                .frame(width: 48, height: 48)
                .background(on ? Color.accentColor.opacity(0.15) : .clear, in: .circle)
                .contentShape(.circle)
        }
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

private struct Scrubber: View {
    @Environment(Player.self) private var player
    @State private var dragged: Double?

    var body: some View {
        let shown = dragged ?? player.position
        VStack(spacing: 2) {
            Slider(value: Binding(get: { min(shown, player.duration) }, set: { dragged = $0 }), in: 0...max(player.duration, 0.1)) { editing in
                if editing {
                    dragged = player.position
                } else if let target = dragged {
                    player.seek(to: target)
                    dragged = nil
                }
            }
            .accessibilityLabel("Position")
            .accessibilityValue("\(formatTime(shown)) of \(formatTime(player.duration))")
            HStack {
                Text(formatTime(shown))
                Spacer()
                Text("-" + formatTime(player.duration - shown))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }
}

/// The system's own AirPlay and Bluetooth picker.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .secondaryLabel
        view.activeTintColor = UIColor(named: "AccentColor")
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

/// Exactly what will play, in order: songs queued by hand, then the rest of the list.
struct QueueView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let queue = player.queue
        NavigationStack {
            List {
                if !queue.queued.isEmpty {
                    Section {
                        ForEach(queue.queued) { row($0) }
                            .onMove { player.moveQueued(from: $0, to: $1) }
                            .onDelete { offsets in player.removeUpcoming(Set(offsets.map { queue.queued[$0].id })) }
                    } header: {
                        HStack {
                            Text("Queued by You")
                            Spacer()
                            Button("Clear") { player.clearQueued() }.font(.subheadline).textCase(nil).frame(minHeight: 44)
                        }
                    }
                }
                if !queue.rest.isEmpty {
                    Section(queue.sourceName.isEmpty ? "Then" : "Then from \(queue.sourceName)") {
                        ForEach(queue.rest) { row($0) }
                            .onMove { player.moveRest(from: $0, to: $1) }
                            .onDelete { offsets in player.removeUpcoming(Set(offsets.map { queue.rest[$0].id })) }
                    }
                }
                if queue.repeatMode != .off, !(queue.queued.isEmpty && queue.rest.isEmpty) {
                    Label(
                        queue.repeatMode == .one ? "Repeat is on for the current song, so it plays again first." : "Then it starts over, because repeat is on.",
                        systemImage: "repeat")
                    .font(.footnote).foregroundStyle(.secondary).listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .overlay {
                if queue.queued.isEmpty, queue.rest.isEmpty {
                    ContentUnavailableView(
                        "Nothing Up Next", systemImage: "list.bullet",
                        description: Text(queue.repeatMode == .off
                            ? "Swipe right on any song to play it next."
                            : "Repeat is on, so playback starts over after this song."))
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        // The controls behind would show through the default half-height background.
        .presentationBackground(Color(.systemBackground))
    }

    private func row(_ entry: PlayQueue.Entry) -> some View {
        Button { player.jump(to: entry) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.tracks[entry.track]?.title ?? "")
                Text(store.tracks[entry.track]?.displayArtist ?? "").font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Plays this song now")
        .accessibilityIdentifier("upNext-\(store.tracks[entry.track]?.title ?? "")")
    }
}

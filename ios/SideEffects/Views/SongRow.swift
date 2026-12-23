import SwiftUI

/// One song in a list. Tapping it plays the list from here.
struct SongRow: View {
    let id: String
    /// Shown instead of artwork on album pages.
    var number: Int?
    var showsNumber = false
    let play: () -> Void

    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(AppState.self) private var app
    @ScaledMetric(relativeTo: .body) private var artworkSize = 46.0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let track = store.tracks[id] {
            HStack(spacing: 8) {
                Button(action: play) { content(track) }
                    .buttonStyle(.plain)
                Menu { SongActions(id: id) } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.secondary)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("More for \(track.title)")
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 8))
            .contextMenu { SongActions(id: id) }
            .swipeActions(edge: .leading) {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    player.playNext([id])
                    app.show("Playing next")
                }
                .tint(.accent)
            }
        }
    }

    private func content(_ track: Track) -> some View {
        let isCurrent = player.queue.current?.track == id
        return HStack(spacing: 12) {
            if showsNumber {
                Group {
                    if isCurrent { nowPlayingMark } else { Text(number.map(String.init) ?? "–").monospacedDigit() }
                }
                .foregroundStyle(.secondary)
                .frame(minWidth: 26)
            } else if !typeSize.isAccessibilitySize {
                ArtworkView(artwork: track.artwork, seed: track.album.isEmpty ? track.title : track.album)
                    .frame(width: min(artworkSize, 64))
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.45))
                            nowPlayingMark.foregroundStyle(.white)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                Text(track.displayArtist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            }
            Spacer(minLength: 0)
            if track.loved {
                Image(systemName: "heart.fill")
                    .font(.caption)
                    .foregroundStyle(.accent)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
        .frame(minHeight: 48)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(track.title), \(track.displayArtist)")
        .accessibilityValue([isCurrent ? "Current song" : nil, track.loved ? "Favorite" : nil].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint("Plays this song")
    }

    private var nowPlayingMark: some View {
        Image(systemName: "waveform")
            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
    }
}

/// The same actions wherever a song appears.
struct SongActions: View {
    let id: String
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(AppState.self) private var app

    var body: some View {
        if let track = store.tracks[id] {
            Section {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    player.playNext([id])
                    app.show("Playing next")
                }
                Button("Add to Queue", systemImage: "text.append") {
                    player.addToQueue([id])
                    app.show("Added to queue")
                }
                Button("Add to Playlist…", systemImage: "music.note.list") { app.sheet = .addToPlaylist([id]) }
                Button(track.loved ? "Remove Favorite" : "Favorite", systemImage: track.loved ? "heart.slash" : "heart") {
                    store.toggleLoved(id)
                }
            }
            Section {
                Button("Edit Details…", systemImage: "pencil") { app.sheet = .edit([id]) }
                if let album = store.album(of: track) {
                    Button("Go to Album", systemImage: "square.stack") { app.open(.album(album.id)) }
                }
                if let artist = track.artists.first {
                    Button("Go to Artist", systemImage: "music.microphone") { app.open(.artist(artist)) }
                }
            }
            Button("Remove from iPhone…", systemImage: "trash", role: .destructive) { app.removing = [id] }
        }
    }
}

/// Songs in order. A playlist can hold the same song twice, so rows are told apart by occurrence.
struct SongRows: View {
    let songs: [String]
    let source: String
    var numbers = false
    /// The complete list to play from, when these rows are only a part of it.
    var playlist: [String]?

    @Environment(Player.self) private var player
    @Environment(LibraryStore.self) private var store

    var body: some View {
        ForEach(occurrences(songs)) { row in
            SongRow(id: row.song, number: store.tracks[row.song]?.trackNumber, showsNumber: numbers) {
                let list = playlist ?? songs
                let index = playlist == nil ? row.index : list.firstIndex(of: row.song) ?? 0
                player.play(list, at: index, from: source)
            }
        }
    }
}

struct SongOccurrence: Identifiable {
    let id: String
    let song: String
    let index: Int
}

func occurrences(_ songs: [String]) -> [SongOccurrence] {
    var seen: [String: Int] = [:]
    return songs.enumerated().map { index, song in
        let count = seen[song, default: 0]
        seen[song] = count + 1
        return SongOccurrence(id: count == 0 ? song : "\(song)#\(count)", song: song, index: index)
    }
}

/// Play and Shuffle at the top of a list.
struct PlayButtons: View {
    let songs: [String]
    let source: String
    @Environment(Player.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Button { player.play(songs, from: source, shuffle: false) } label: {
                // Lists tint a label's icon with the accent color, which vanishes on this button.
                Label { Text("Play") } icon: { Image(systemName: "play.fill").foregroundStyle(.white) }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.buttonFill)
            Button { player.shuffle(songs, from: source) } label: {
                Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .fontWeight(.semibold)
        .disabled(songs.isEmpty)
        .listRowSeparator(.hidden)
    }
}

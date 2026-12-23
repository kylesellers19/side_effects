import SwiftUI

/// Edits one song or several at once. In the Inbox it also confirms suggested details.
struct EditDetailsView: View {
    enum Mode { case edit, review }

    let tracks: [Track]
    let mode: Mode
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var artist: String
    @State private var album: String
    @State private var albumArtist: String
    @State private var genre: String
    @State private var trackNumber: String
    @State private var year: String
    private let original: [String]

    init(tracks: [Track], mode: Mode) {
        self.tracks = tracks
        self.mode = mode
        /// The value every song shares, or nothing when they differ.
        func shared(_ value: (Track) -> String) -> String {
            let values = Set(tracks.map(value))
            return values.count == 1 ? values.first! : ""
        }
        let values = [
            shared(\.title), shared { $0.artists.joined(separator: "; ") }, shared(\.album),
            shared { $0.albumArtists.joined(separator: "; ") }, shared { $0.genres.joined(separator: "; ") },
            shared { $0.trackNumber.map(String.init) ?? "" }, shared { $0.year.map(String.init) ?? "" },
        ]
        original = values
        _title = State(initialValue: values[0])
        _artist = State(initialValue: values[1])
        _album = State(initialValue: values[2])
        _albumArtist = State(initialValue: values[3])
        _genre = State(initialValue: values[4])
        _trackNumber = State(initialValue: values[5])
        _year = State(initialValue: values[6])
    }

    private var single: Track? { tracks.count == 1 ? tracks[0] : nil }

    private var canSave: Bool {
        if single != nil { return !title.trimmed.isEmpty && (mode == .edit || !artist.trimmed.isEmpty) }
        return mode == .edit || tracks.map(edited).allSatisfy(\.isComplete)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if single != nil { field("Title", $title) }
                    field("Artist", $artist)
                    field("Album", $album)
                } footer: {
                    Text(footer)
                }
                Section {
                    field("Album Artist", $albumArtist)
                    field("Genre", $genre)
                    if single != nil { field("Track Number", $trackNumber).keyboardType(.numberPad) }
                    field("Year", $year).keyboardType(.numberPad)
                }
                if let track = single, mode == .edit {
                    Section("About This Song") {
                        LabeledContent("Length", value: formatTime(track.duration))
                        LabeledContent("Plays", value: track.plays.formatted())
                        LabeledContent("Added", value: track.addedAt.formatted(date: .abbreviated, time: .omitted))
                        LabeledContent("Kind", value: track.fileExtension.uppercased())
                    }
                }
            }
            .navigationTitle(tracks.count == 1 ? (mode == .review ? "Check Details" : "Edit Details") : "\(tracks.count) Songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .review ? "Add" : "Save", action: save).disabled(!canSave)
                }
            }
        }
    }

    private var footer: String {
        if tracks.count > 1 { return "Fields left empty keep each song's own value." }
        if mode == .review { return "Suggested from the file's name. A title and an artist are needed. Separate several artists with a semicolon." }
        return "Separate several artists with a semicolon. The audio file and your Mac's library aren't changed."
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(label, text: text, prompt: Text(tracks.count > 1 ? "Keep as is" : "None"))
                .accessibilityLabel(label)
        }
    }

    private func edited(_ track: Track) -> Track {
        var track = track
        func list(_ text: String) -> [String] { text.split(separator: ";").map { String($0).trimmed }.filter { !$0.isEmpty } }
        /// Untouched fields never overwrite anything, so songs keep values that differ.
        func changed(_ index: Int, _ value: String) -> Bool { value.trimmed != original[index] && (single != nil || !value.trimmed.isEmpty) }
        if changed(0, title) { track.title = title.trimmed }
        if changed(1, artist) { track.artists = list(artist) }
        if changed(2, album) { track.album = album.trimmed }
        if changed(3, albumArtist) { track.albumArtists = list(albumArtist) }
        if changed(4, genre) { track.genres = list(genre) }
        if changed(5, trackNumber) { track.trackNumber = Int(trackNumber.trimmed) }
        if changed(6, year) { track.year = Int(year.trimmed) }
        return track
    }

    private func save() {
        let songs = tracks.map(edited)
        if mode == .review { store.accept(songs) } else { store.update(songs) }
        dismiss()
    }
}

extension Track {
    var isComplete: Bool { !title.trimmed.isEmpty && !artists.isEmpty }
}
